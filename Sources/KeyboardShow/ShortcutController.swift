import Foundation
import AppKit
import SwiftUI
import SignalCore
import KeyboardHID
import MacSignals

/// Observe only the three explicitly requested inputs. All callbacks are on
/// the main run loop. Never log presses, commands, recent keys or other apps.
@MainActor final class ShortcutController: ObservableObject {
    @Published private(set) var preferences = LaunchPreferences()
    @Published private(set) var ready = false
    @Published private(set) var issue = ""
    @Published private(set) var result = ""
    @Published private(set) var testing = false
    @Published private(set) var detected = Set<LaunchKey>()
    @Published private(set) var installed = Set<LaunchApp>()
    @Published var focused:LaunchKey?
    private let store:LocalStore
    private let sample:Bool
    private var mapping:ShortcutMapping?
    private var observer:OpaquePointer?
    private var latch=LaunchLatch()
    private var connectedKeys=Set<LaunchKey>()
    private let uptime: () -> TimeInterval
    private var verifyAt: TimeInterval = 0
    private var until = Date.distantPast
    private var messageUntil = Date.distantPast
    private enum Retry { case none, automatic, manual }
    private var retryMode = Retry.none
    private var retryDelay: TimeInterval = 3
    private var pendingCleanup=false
    private var inactive=false
    private var ending=false
    private var secure=false
    private var generation:UInt64=0
    private var launching=Set<LaunchApp>()
    var lights = Configuration()
    private var wanted: Set<LaunchKey> {
        guard preferences.enabled else {return []}
        return Set(LaunchKey.allCases.filter { preferences[$0] != .none })
    }
    var status:String {
        if retryMode == .automatic && secure {return "安全输入结束后自动重试按键设置"}
        if !issue.isEmpty {return issue}
        if secure && pendingCleanup && !preferences.enabled {return "安全输入结束后自动应用按键设置"}
        if !preferences.enabled {return "未开启，三个键保留原有功能"}
        if !preferences.hasBindings {return "请为至少一个键选择应用"}
        if inactive {return "锁屏期间暂停按键启动"}
        if secure {return "macOS 安全输入已开启，按键启动将在结束后自动恢复"}
        if ready {return "已连接 MK870，单按即可打开或切换应用"}
        return "等待连接有线 MK870"
    }
    var needsRetry: Bool { retryMode != .none && !sample }
    init(store:LocalStore,snapshot:Bool,uptime:@escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }){
        self.store=store
        self.sample=snapshot
        self.uptime=uptime
        if snapshot {
            preferences.enabled=true
            ready=true
            installed=[.codex,.feishu,.wechat]
        }
    }
    func start(lights:Configuration) {
        guard !sample else {return}
        self.lights=lights
        refreshApps()
        do {
            mapping=ShortcutMapping(store:store)
            pendingCleanup=true
            preferences=try store.launchPreferences()
        } catch {fail("按键启动设置或恢复记录异常，请检查后重试。");return}
        check(secure:ks_secure() != 0,force:true)
    }
    func refreshApps() {
        guard !sample else {return}
        installed=Set(LaunchApp.allCases.filter { Self.url($0) != nil })
    }
    static func url(_ app:LaunchApp) -> URL? {
        let running=NSRunningApplication.runningApplications(withBundleIdentifier:app.bundleID).first(where:{!$0.isTerminated})
        guard let path=running?.bundleURL ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier:app.bundleID),
              path.isFileURL,path.pathExtension.lowercased()=="app",
              Bundle(url:path)?.bundleIdentifier == app.bundleID else {return nil}
        return path
    }
    func save(_ value:LaunchPreferences) {
        guard !sample,!ending,value != preferences else {return}
        do {try store.saveLaunchPreferences(value)}
        catch {tell("无法保存按键设置，仍使用原配置。");return}
        endTest()
        preferences=value
        generation &+= 1
        if !value.enabled || wanted != connectedKeys {
            guard disconnect() else {return}
        }
        clearFailure()
        check(secure:ks_secure() != 0,force:true)
        if issue.isEmpty {
            if pendingCleanup {tell("已保存，安全输入结束后自动应用按键设置")}
            else {tell(value.enabled ? "按键设置已保存在这台 Mac 上" : "已关闭按键启动并恢复原有按键功能")}
        }
    }
    func retry() {
        guard !sample,!ending,!inactive,!secure,ks_secure()==0 else {return}
        clearFailure()
        guard disconnect() else {return}
        start(lights:lights)
    }
    func suspend(){
        inactive=true
        endTest()
        _=disconnect()
    }
    func wake(){
        inactive=false
        verifyAt = 0
        check(secure:ks_secure() != 0,force:true)
    }
    func shutdown() {
        ending=true
        endTest()
        _=disconnect()
    }
    private func clearFailure(){
        retryMode = .none
        retryDelay = 3
        if !issue.isEmpty {issue=""}
    }
    private func fail(_ reason:String,automatic:Bool = false){
        // A failed cleanup (including another suspend) must never turn an
        // external mapping conflict into permission to install again.
        if automatic && retryMode == .manual {return}
        ready=false
        retryMode = automatic ? .automatic : .manual
        if automatic {
            verifyAt = uptime() + retryDelay
            retryDelay = min(30,retryDelay * 2)
        }
        issue=reason
    }
    private func stopForReview(_ reason:String) {
        fail(reason)
        _=disconnect()
    }
    private func tell(_ text:String) {
        messageUntil=Date().addingTimeInterval(5)
        result=text
    }
    private func disconnect() -> Bool {
        generation &+= 1
        if let observer {ks_shortcut_close(observer);self.observer=nil}
        latch=LaunchLatch()
        connectedKeys=[]
        if ready {ready=false}
        pendingCleanup=true
        if ks_secure() != 0 {return true}
        return cleanMappings()
    }
    private func cleanMappings() -> Bool {
        do {try mapping?.restore();pendingCleanup=false;return true}
        catch DeviceProblem.secure {return false}
        catch ShortcutMappingIssue.service, ShortcutMappingIssue.rejected {
            fail("暂时无法恢复亮度键，将自动重试。",automatic:true)
            return false
        }
        catch {fail("未能恢复两个亮度键，请接回原键盘并重试。");return false}
    }
    func check(secure nowSecure:Bool,force:Bool = false) {
        guard !sample,!ending else {return}
        let now=Date()
        if testing && now>=until {endTest()}
        if !result.isEmpty && now>=messageUntil {result=""}
        if nowSecure != secure {
            secure=nowSecure
            latch=LaunchLatch()
            generation &+= 1
            objectWillChange.send()
            if let observer {ks_shortcut_protect(observer,secure ? 1 : 0)}
            if secure {endTest();return}
            verifyAt = 0
        }
        guard !secure,!inactive,retryMode != .manual else {return}
        let tick = uptime()
        if retryMode == .automatic {
            guard force || tick >= verifyAt else {return}
            // Rebuild the HID service client just as a manual retry would. Keep
            // the existing preferences and finish any pending cleanup first.
            mapping = ShortcutMapping(store:store)
            retryMode = .none
            issue = ""
        }
        if pendingCleanup && !cleanMappings() {return}
        guard !wanted.isEmpty else {return}
        guard force || tick>=verifyAt else {return}
        verifyAt=tick+3
        if let observer {
            let state = ks_shortcut_check(observer)
            if state == KS_SECURE {return}
            if state == KS_OK {
                do {try mapping?.verify()}
                catch DeviceProblem.secure {return}
                catch {
                    endTest()
                    if (error as? ShortcutMappingIssue) == .service {
                        guard disconnect() else {return}
                        fail("MK870 亮度键服务暂未就绪，将自动重连。",automatic:true)
                    } else {
                        stopForReview("检测到其他键盘映射变化，已保留外部设置，请核对后重试。")
                    }
                }
                return
            }
            endTest()
            guard disconnect() else {return}
        }
        var pointer:OpaquePointer?
        let code=ks_shortcut_open(&pointer,{ctx,col,down,source in
            guard let ctx else {return}
            MainActor.assumeIsolated {
                let c=Unmanaged<ShortcutController>.fromOpaque(ctx).takeUnretainedValue()
                c.receive(Int(col),down:down != 0,source:Int(source))
            }
        },Unmanaged.passUnretained(self).toOpaque())
        guard code==KS_OK, let pointer else {
            if code==KS_DISCONNECTED || code==KS_SECURE || code==KS_BUSY {
                if !issue.isEmpty {issue=""}
            } else if code==KS_DENIED {fail("请在系统设置的「输入监控」中允许 Keyboard Show。")}
            else if code==KS_MULTIPLE {fail("检测到多把匹配键盘，只保留一把后重试。")}
            else {fail("无法访问这把 MK870 的三个启动键，请重新连接后重试。")}
            return
        }
        observer=pointer
        do {
            guard let mapping else {throw ShortcutMappingIssue.recovery}
            try mapping.install(location:ks_shortcut_location(pointer),for:wanted)
            try mapping.verify()
            connectedKeys=wanted
            clearFailure()
            ready=true
        } catch DeviceProblem.secure {
            _=disconnect()
        } catch ShortcutMappingIssue.conflict {
            stopForReview("ScrLk 或 Pause 已有自定义映射，已保留原设置。取消冲突绑定后重试。")
        } catch ShortcutMappingIssue.service {
            guard disconnect(), !pendingCleanup else {return}
            fail("MK870 亮度键服务暂未就绪，将自动重连。",automatic:true)
        } catch ShortcutMappingIssue.rejected, ShortcutMappingIssue.changed {
            // Only during initial setup. A change to a working mapping above
            // still requires review, so we don't fight another keyboard tool.
            guard disconnect(), !pendingCleanup else {return}
            fail("亮度键设置暂未生效，将自动重试。若持续失败，请检查输入监控。",automatic:true)
        } catch {
            stopForReview("无法核对亮度键恢复记录，请检查后重试。")
        }
    }
    func beginTest(){
        guard ready,!inactive,!secure,!sample,ks_secure()==0 else {return}
        detected=[]
        testing=true
        result=""
        until=Date().addingTimeInterval(20)
        generation &+= 1
    }
    func endTest() {
        if testing {testing=false;detected=[];generation &+= 1}
    }
    private func receive(_ column:Int,down:Bool,source:Int) {
        let flags=CGEventSource.flagsState(.combinedSessionState)
        let modifiers:CGEventFlags=[.maskShift,.maskAlternate,.maskCommand,.maskControl]
        let allowed=ready && !inactive && !ending && !secure && ks_secure()==0 && flags.intersection(modifiers).isEmpty
        guard let key=latch.press(column:column,down:down,source:source,eligible:allowed,at:ProcessInfo.processInfo.systemUptime),
              connectedKeys.contains(key) else {return}
        if testing {
            detected.insert(key)
            if detected.isSuperset(of:connectedKeys){until=min(until,Date().addingTimeInterval(3))}
            return
        }
        let version=generation
        DispatchQueue.main.async { [weak self] in
            guard let self, self.generation==version,self.ready,!self.testing,!self.inactive,!self.ending,
                let app=self.preferences.destination(key,lights:self.lights) else {return}
            self.open(app)
        }
    }
    func open(_ app:LaunchApp) {
        guard !sample,!ending,!testing,!inactive,!secure,ks_secure()==0,!launching.contains(app) else {return}
        guard let appURL=Self.url(app) else {
            refreshApps()
            tell("未找到 "+app.name+"，请检查是否已安装。")
            return
        }
        launching.insert(app)
        let launch=NSWorkspace.OpenConfiguration()
        launch.activates=true
        launch.createsNewApplicationInstance=false
        launch.addsToRecentItems=false
        NSWorkspace.shared.openApplication(at:appURL,configuration:launch) { [weak self] running,error in
            DispatchQueue.main.async {
                guard let self else {return}
                self.launching.remove(app)
                guard !self.ending,!self.inactive,!self.secure,ks_secure()==0 else {return}
                if let running, error == nil, running.bundleIdentifier == app.bundleID {
                    if running.isHidden { running.unhide() }
                } else {
                    self.tell("未能打开 "+app.name+"，请在访达中检查应用。")
                }
            }
        }
    }
}
