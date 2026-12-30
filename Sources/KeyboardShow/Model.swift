import AppKit
import SwiftUI
import ServiceManagement
import SignalCore
import MacSignals
import KeyboardHID

/// Ship one version number in the application bundle. A standalone preview
/// binary has no Info.plist, so indicate a local build instead.
enum AppVersion {
    static let display: String = Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "local"
}

enum Screen: String, CaseIterable, Identifiable {
    case lights = "提醒灯", shortcuts = "按键启动", settings = "运行设置", diagnostics = "设备自检"
    var id: String { rawValue }
}

enum SessionState { case preview, running, recovery }

/// Explicit acceptance run only. Ordinary launches don't write a history.
private final class ValidationLog {
    private let url: URL
    private let date = ISO8601DateFormatter()
    init(root:URL) {
        url = root.appendingPathComponent("verification.log")
        date.formatOptions = [.withInternetDateTime,.withFractionalSeconds]
        try? FileManager.default.createDirectory(at:root,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        if !FileManager.default.fileExists(atPath:url.path) {
            FileManager.default.createFile(atPath:url.path,contents:nil,attributes:[.posixPermissions:0o600])
        }
    }
    func line(_ value:String) {
        guard let h = try? FileHandle(forWritingTo:url) else { return }
        defer { try? h.close() }
        _ = try? h.seekToEnd()
        try? h.write(contentsOf: Data("\(date.string(from:Date())) \(value)\n".utf8))
    }
}

// Only the keyboard drawing observes per-pulse updates.
@MainActor final class ColumnPreview: ObservableObject {
    @Published var levels: [UInt8]?
}

@MainActor final class ShowModel: ObservableObject {
    @Published var screen: Screen = .lights
    @Published private(set) var config = Configuration()
    @Published var draft = Configuration()
    @Published var simulation = false
    func previewIdle() {
        guard screenOnly else {return}
        readings.update([.codex:.clear,.feishu:.clear,.wechat:.clear],enabled:config.enabled,at:now)
    }
    @Published var simulated = Set(Origin.allCases)
    @Published var selected: Origin = .codex
    @Published private(set) var readings = SignalState()
    @Published private(set) var phase: SessionState = .preview
    @Published private(set) var session: LightingSession?
    @Published private(set) var lastReceipt: Receipt?
    @Published private(set) var legacyPending = false
    @Published private(set) var action: DeviceEvent.Action?
    @Published private(set) var hardwareError: DeviceProblem?
    @Published private(set) var connected = false
    @Published private(set) var verified = false
    @Published private(set) var secure = false
    @Published private(set) var testing: Int?
    @Published private(set) var reconnect = false
    private(set) var pulseCount = 0
    @Published private(set) var now = Date()
    @Published private(set) var login = false
    @Published private(set) var pendingLogin = false
    @Published private(set) var lastVerified: Date?
    @Published private(set) var stats = Statistics()
    @Published private(set) var stopping = false
    @Published private(set) var waiting = false
    @Published var notice = ""
    @Published var alertMessage: String?
    private let store: LocalStore
    private let hardware: DeviceSession
    // The .utility timer policy coalesced 25/50 ms report gaps into ~100 ms
    // on the test Mac. Leave the guard intervals intact and use standard QoS.
    private let usb = DispatchQueue(label:"KeyboardShow.USB",qos:.default)
    private let sampling = DispatchQueue(label:"KeyboardShow.sources",qos:.utility)
    private let log: ValidationLog?
    private var frames = FrameQueue()
    private var timer: Timer?
    private var effects = Effects()
    private var sending = false
    private var pulseTimer: Timer?
    private var testStart: TimeInterval?
    private var requireMonitor = false
    private var registry: UInt64?
    private var shouldConnect = false
    let columnPreview = ColumnPreview()
    let shortcuts:ShortcutController
    private var lastPulseLevels: [UInt8]? {
        get { columnPreview.levels }
        set { if columnPreview.levels != newValue { columnPreview.levels = newValue } }
    }
    var liveImage: BoardImage? {
        guard !simulation, !dirty, phase == .running, !screenOnly, session?.confirmed.isReminder == true else { return nil }
        return session?.confirmed
    }
    private var loggedPulses = 0
    private var previousRevision:UInt64?
    private var refreshAfter = Date.distantPast
    private var lastPoll = Date.distantPast
    private var lastCheck = Date.distantPast
    private var nextUSB = Date.distantPast
    private var lastNotice = Date.distantPast
    private var sleep = false
    private var screenLocked = false
    private var lockScreenVisible:Bool {
        (CGSessionCopyCurrentDictionary() as? [String:Any])?["CGSSessionScreenIsLocked"] as? Bool == true
    }
    private var polling = false
    private var preferenceError = false
    private var screenOnly: Bool
    private var done: (()->Void)?
    private var submittedAt:TimeInterval?
    private var lastChangeDelay: Double?
    private var longestDelay: Double = 0
    private var logUntil = Date().addingTimeInterval(10*3600)
    var updateBar: (() -> Void)?
    var dirty: Bool { draft != config }
    var liveSet: Set<Origin> { readings.active }
    var preview: Frame { Frame(draft,active:simulation ? simulated : currentSources,simulated:simulation || testing != nil) }
    var locked: Bool { phase == .recovery || stopping || action == .start || testing != nil }
    var canTest: Bool {
        phase == .running && !dirty && !stopping && !screenLocked && hardwareError == nil &&
        session?.confirmed.isReminder == true && !simulation
    }
    var snapshot: Bool { screenOnly }
    private var currentSources:Set<Origin> {
        guard let i = testing else { return liveSet }
        if i == 3 { return Set(Origin.allCases) }
        let anchor = KeyPosition.supported[i]
        return Set(config.rules.filter{$0.value.position == anchor}.keys)
    }
    var testText:String {
        guard let testing else { return "" }
        return ["左列","中列","右列","全部三列"][testing] + "试灯中"
    }
    var canStart: Bool {
        connected && action == nil && !screenLocked && !dirty && !preferenceError && !config.enabled.isEmpty &&
        phase == .preview && !locked && config.valid && !simulation && hardwareError == nil
    }
    var waitingForLightAccess:Bool {
        phase == .preview && shouldConnect && hardwareError == .secure
    }
    // A pending change to the saved mode must wait. The current LED mode
    // can still render all temporary samples while the keyboard is protected.
    var waitingForInputEnd:Bool {
        guard secure, let session else { return false }
        return session.confirmed.light != Frame(config,active:[]).light
    }
    var statusTitle: String {
        if phase == .recovery { return "旧版记录" }
        if stopping { return "正在关闭" }
        if hardwareError == .secure { return "灯光受限" }
        if phase == .running {
            if waitingForInputEnd { return "等待切换" }
            if testing != nil { return testText }
            if hardwareError != nil { return "等待设备" }
            if action == .apply { return "正在同步" }
            if waiting { return "待同步" }
            return "联动中"
        }
        return "仅预览"
    }
    var deviceTitle:String {
        if let hardwareError { return hardwareError.label }
        if verified { return "MK870 · 1056 · 2.01" }
        return connected ? "已检测到 USB 键盘" : "正在检测设备"
    }
    var shortInfo:String {
        if phase == .recovery {
            return hardwareError?.label ?? "检测到旧版未完成的接管记录"
        }
        if hardwareError == .secure && (phase == .running || shouldConnect) {
            return "系统暂不允许访问灯光，安全输入结束后自动重试。菜单栏仍显示提醒。"
        }
        if let hardwareError { return hardwareError.label }
        if waitingForInputEnd { return "安全输入结束后自动切换灯光模式" }
        if secure && shortcuts.preferences.enabled {
            return "安全输入期间暂停按键启动，结束后自动恢复"
        }
        if testing != nil { return testText + "，结束后自动跟随真实提醒" }
        if let session {
            let counts = "本次灯图保存 \(session.pictures) 次  ·  模式设置 \(session.modes) 次"
            let standby = config.darkStandby ? "九键待机熄灭" : "九键待机常亮"
            let single = config.base == .white ? "提醒时按列闪白" : "各列共用底色闪烁"
            return "\(standby)，\(single)  ·  \(counts)"
        }
        if !connected { return "检测键盘中" }
        return "屏幕预览不会写入键盘"
    }

    init(snapshot:Bool = false, validation:Bool = false) {
        let store = LocalStore()
        self.store = store
        self.shortcuts = ShortcutController(store:store,snapshot:snapshot)
        self.hardware = DeviceSession(store:store)
        self.screenOnly = snapshot
        self.log = validation && !snapshot ? ValidationLog(root:store.root) : nil
        if snapshot {
            connected = true
            verified = true
            lastVerified = now
            readings.update([.codex:.active,.feishu:.clear,.wechat:.active],enabled:config.enabled,at:now)
            return
        }
        do { config = try store.preferences(migrate:true); draft = config }
        catch { preferenceError = true; alertMessage = "偏好文件无法读取。请检查设置并重新应用。"; config.rules.keys.forEach{config.rules[$0]?.enabled = false} }
        do {
            legacyPending = try store.legacySession() != nil
            if legacyPending { phase = .recovery; hardwareError = .pending }
        } catch { phase = .recovery; hardwareError = .backup }
        reconnect = (try? store.reconnect()) ?? false
        shouldConnect = reconnect && phase == .preview && !preferenceError
        refreshLogin()
        audit("launch version=\(AppVersion.display) phase=\(phase) pending=\(legacyPending) dark_standby=\(config.darkStandby)")
    }
    static let formatter: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"; return f
    }()
    static func time(_ date:Date) -> String { formatter.string(from:date) }
    private func audit(_ value:String) {
        if Date() < logUntil { log?.line(value) }
    }
    func start() {
        guard !screenOnly, timer == nil else { return }
        shortcuts.start(lights:config)
        let t = Timer(timeInterval:1,repeats:true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        t.tolerance = 0.08
        timer = t
        RunLoop.main.add(t,forMode:.common)
        tick()
    }
    func suspend() {
        sleep = true
        shortcuts.suspend()
        endTest()
        cancelPulseTimer()
        audit("sleep")
    }
    func wake() {
        sleep = false
        if !lockScreenVisible { shortcuts.wake() }
        requireMonitor = phase == .running
        effects.invalidate()
        refresh()
        lastCheck = .distantPast
        nextUSB = .distantPast
        audit("wake")
        tick()
    }
    func refresh() {
        refreshAfter = Date()
        lastPoll = .distantPast
    }
    private func tick() {
        guard !sleep, !screenOnly else { return }
        if !notice.isEmpty && Date().timeIntervalSince(lastNotice) > 5 { notice = "" }
        let lockedNow = lockScreenVisible
        if screenLocked != lockedNow {
            screenLocked = lockedNow
            if lockedNow {
                cancelPulseTimer()
                endTest()
                shortcuts.suspend()
            } else {
                shortcuts.wake()
                requireMonitor = phase == .running
                effects.invalidate()
                nextUSB = .distantPast
                refresh()
            }
        }
        guard !screenLocked else { return }
        let blocked = ks_secure() != 0
        shortcuts.check(secure:blocked)
        if secure != blocked {
            secure = blocked
            audit("secure=\(secure)")
            if !secure {
                nextUSB = .distantPast
                if hardwareError == .secure { lastCheck = .distantPast }
                refresh()
            }
            updateBar?()
        }
        // Unlock/secure transitions above may have advanced refreshAfter.
        // Timestamp the sample after them so the first new result is usable.
        let at = Date()
        if !polling && (at.timeIntervalSince(lastPoll) >= 2.75 || at < lastPoll) {
            polling = true
            lastPoll = at
            let enabled = config.enabled
            let running = readings.running.intersection(enabled)
            let watchIdentity = phase == .running && !stopping
            sampling.async { [weak self] in
                let sample = autoreleasepool { Sample.collect(enabled, previouslyRunning:running) }
                let identity = watchIdentity ? (try? MK870.registryIdentity()) : nil
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.polling = false
                    guard enabled == self.config.enabled, at >= self.refreshAfter, !self.sleep, !self.screenLocked else { return }
                    if watchIdentity, self.phase == .running, !self.stopping,
                       self.registry != identity, self.action == nil, !self.requireMonitor {
                        self.cancelPulseTimer()
                        self.requireMonitor = true
                        self.effects.invalidate()
                        self.audit("connection_changed")
                    }
                    self.receive(sample)
                }
            }
        }
        // The OS, not the input state alone, determines whether the lighting
        // feature report is available. After a denial, wait for protection to
        // end without polling USB. The source and menu indicators stay live.
        if secure && hardwareError == .secure && !stopping {return}
        if phase == .running, session != nil {
            guard action == nil, at >= nextUSB else { return }
            if stopping { stopWhenReady(); return }
            if requireMonitor { submit(.monitor); return }
            guard let last = stats.last, last >= refreshAfter, at.timeIntervalSince(last) <= 6 else { return }
            let up = ProcessInfo.processInfo.systemUptime
            if let testStart {
                let stage = Int(max(0,up-testStart)/8)
                if stage >= 4 { endTest() }
                else if testing != stage { testing = stage; audit("test_column=\(stage)") }
            }
            project(at:up)
            if let frame = frames.begin(at:up,allowed:!waitingForInputEnd) {
                submit(.apply,frame:frame)
            } else if at.timeIntervalSince(lastCheck) >= 60 && !sending && testing == nil &&
                       (lastPulseLevels == nil || lastPulseLevels == effects.idleLevels || at.timeIntervalSince(lastCheck) >= 63) {
                submit(.monitor)
            } else { pump() }
        } else if phase == .preview, action == nil {
            if shouldConnect && canStart && at >= nextUSB { submit(.start) }
            else if at.timeIntervalSince(lastCheck) >= (shouldConnect ? 4 : 30) { submit(.inventory) }
        }
    }

    private func project(at up:TimeInterval) {
        guard phase == .running, !stopping else { return }
        var cfg = config.forDisplay(confirmed:session?.confirmed,secureInput:secure)
        if testing != nil { for o in Origin.allCases { cfg.rules[o]?.enabled = true } }
        effects.update(cfg,active:currentSources)
        guard let target = effects.target else { return }
        if frames.desired?.light != target.light {
            frames.update(target,at:up)
            DispatchQueue.main.asyncAfter(deadline:.now()+1.02) { [weak self] in
                guard let self, self.phase == .running, !self.sleep, !self.screenLocked else { return }
                self.tick()
            }
        }
        let pending = frames.applied?.light != target.light
        if waiting != pending { waiting = pending; updateBar?() }
    }
    private func cancelPulseTimer() {
        pulseTimer?.invalidate()
        pulseTimer = nil
    }
    // Only the USB worker sends a sample. No queued backlog, no picture writes,
    // and a completed sample from the previous state cannot re-arm that state.
    private func pump() {
        cancelPulseTimer()
        guard !screenOnly, !sending, !sleep, !screenLocked, !stopping, !requireMonitor, phase == .running,
              Date() >= nextUSB, action == nil, hardwareError == nil, let session,
              let sampled = stats.last, sampled >= refreshAfter,
              let target = effects.target,
              target.light == session.confirmed.light else { return }
        let up = ProcessInfo.processInfo.systemUptime
        guard let levels = effects.next(at:up,confirmed:session.confirmed) else {
            if effects.due > up && effects.isBlinking {
                let t = Timer(timeInterval:max(0.01,effects.due-up),repeats:false) { [weak self] _ in
                    Task { @MainActor in self?.pump() }
                }
                t.fireDate = Date(timeIntervalSinceNow:max(0.01,effects.due-up))
                t.tolerance = 0.015
                pulseTimer = t
                RunLoop.main.add(t,forMode:.common)
            }
            return
        }
        guard !lockScreenVisible else {return}
        sending = true
        let revision = effects.revision
        let device = hardware
        usb.async { [weak self] in
            let issue:DeviceProblem? = autoreleasepool {
                do { try device.pulse(levels); return nil }
                catch { return (error as? DeviceProblem) ?? .backup }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.sending = false
                guard self.phase == .running, !self.stopping else { return }
                if let issue {
                    self.audit("pulse_error=\(issue.rawValue)")
                    self.hardwareError = issue
                    self.verified = false
                    self.endTest()
                    if issue.temporary || issue == .usb || issue == .unverified || issue == .unexpected {
                        self.requireMonitor = true
                        self.nextUSB = Date().addingTimeInterval(2)
                        self.refresh()
                    } else {
                        self.stopping = true
                        self.stopWhenReady()
                    }
                    self.updateBar?()
                    return
                }
                self.pulseCount += 1
                self.lastPulseLevels = levels
                if self.loggedPulses < 24 || self.pulseCount % 100 == 0 || self.previousRevision != revision || revision != self.effects.revision {
                    self.audit("columns=\(levels.map(String.init).joined()) sent=\(self.pulseCount) usb_ms=\(Int((ProcessInfo.processInfo.systemUptime-up)*1000))")
                    self.loggedPulses += 1
                    self.previousRevision = revision
                }
                self.effects.delivered(levels,revision:revision,at:up)
                self.project(at:ProcessInfo.processInfo.systemUptime)
                self.pump()
            }
        }
    }
    func toggleTest() {
        if testing != nil { endTest() }
        else if canTest {
            testStart = ProcessInfo.processInfo.systemUptime
            testing = 0
            loggedPulses = 0
            audit("test_column=0")
        }
        project(at:ProcessInfo.processInfo.systemUptime)
        pump()
        updateBar?()
    }
    private func endTest() {
        guard testing != nil else { return }
        testing = nil
        testStart = nil
        audit("test_end")
        effects.invalidate()
        updateBar?()
    }
    private func receive(_ s:Sample) {
        now = s.at
        var changed = stats.samples == 0
        for o in Origin.allCases where readings.sources[o]?.reading != s.readings[o] {
            audit("source=\(o.rawValue) state=\(s.readings[o]?.code ?? "unknown")")
            changed = true
        }
        let old = liveSet
        stats.record(s)
        readings.update(s.readings,enabled:config.enabled,at:s.at)
        if stats.samples % 100 == 0 && s.at < logUntil { log?.line(stats.report) }
        if phase == .running && !stopping {
            if old != liveSet { loggedPulses = 0 }
            project(at:ProcessInfo.processInfo.systemUptime)
            pump()
        }
        if changed || old != liveSet { updateBar?() }
    }
    private func submit(_ cmd:DeviceEvent.Action,frame:Frame? = nil) {
        guard !screenOnly, action == nil else { return }
        cancelPulseTimer()
        action = cmd
        if cmd == .apply { submittedAt = frames.changedAt }
        if cmd != .inventory && cmd != .monitor { updateBar?() }
        let device = hardware
        usb.async { [weak self] in
            let outcome = autoreleasepool { device.run(cmd,frame:frame) }
            DispatchQueue.main.async { [weak self] in self?.accept(outcome) }
        }
    }
    private func accept(_ event:DeviceEvent) {
        let previousProblem = hardwareError
        action = nil
        let time = Date()
        lastCheck = time
        let cmd = event.action
        let up = ProcessInfo.processInfo.systemUptime
        if cmd != .inventory || previousProblem != event.problem {
            audit("action=\(cmd.rawValue) result=\(event.problem?.rawValue ?? "ok") changed=\(event.changed) verified=\(event.verified) used=\(event.session?.used ?? event.receipt?.used ?? 0) duration_ms=\(Int(event.duration*1000))")
        }
        if cmd == .stop {
            let issue = event.problem ?? hardwareError
            resetLink()
            lastReceipt = event.receipt
            if event.changed { pulseCount += 1 }
            if let issue {
                verified = false
                if issue == .external {
                    hardwareError = nil
                    remember(false)
                    feedback("已保留手动选择的灯效，可重新开启联动")
                } else {
                    hardwareError = issue
                    if issue == .offline || issue == .ambiguous { connected = false }
                    feedback("已停止联动，未更改键盘模式")
                }
            } else {
                feedback("已关闭联动，键盘保留待机灯光")
            }
            updateBar?()
            completeExit()
            return
        }
        if let issue = event.problem {
            hardwareError = issue
            verified = false
            if issue == .ambiguous || issue == .offline || issue == .unsupported { connected = false }
            if issue == .secure { nextUSB = time.addingTimeInterval(2) }
            if cmd == .apply { frames.deferWrite() }
            if cmd == .start {
                if issue == .secure && !stopping && done == nil {shouldConnect = true}
                stopping = false
                if !issue.temporary { shouldConnect = false }
                else { nextUSB = time.addingTimeInterval(3) }
            }
            if phase == .running {
                endTest()
                if issue.temporary && !stopping && done == nil {
                    requireMonitor = true
                    nextUSB = time.addingTimeInterval(2)
                    refresh()
                } else {
                    stopping = true
                    stopWhenReady()
                }
            } else {
                if cmd == .restore || (cmd == .start && issue != .secure) || cmd == .check { screen = .diagnostics }
                if issue == .pending {
                    legacyPending = (try? store.legacySession()) != nil
                    if legacyPending { phase = .recovery }
                }
                completeExit()
            }
            updateBar?()
            return
        }
        connected = true
        if let id = event.registry { registry = id }
        if cmd == .inventory {
            if previousProblem?.temporary == true || previousProblem == .ambiguous || previousProblem == .unsupported {
                hardwareError = nil
            }
        } else {
            hardwareError = nil
            if event.verified { verified = true; lastVerified = time }
        }
        switch cmd {
        case .inventory: break
        case .monitor:
            if requireMonitor { effects.invalidate() }
            requireMonitor = false
            project(at:up)
            pump()
        case .check:
            feedback(phase == .running ? "已核对联动模式" : "当前灯效读取正常，可以开启联动")
        case .start:
            phase = .running
            session = event.session
            shouldConnect = false
            effects = Effects()
            pulseCount = 0
            lastPulseLevels = nil
            requireMonitor = false
            if !stopping { remember(true) }
            simulation = false
            frames.reset()
            refresh()
            feedback("已开启键盘联动，关闭窗口后继续运行")
        case .apply:
            session = event.session
            let delay = up - (submittedAt ?? frames.changedAt)
            submittedAt = nil
            frames.finish(success:true)
            effects.invalidate()
            lastPulseLevels = nil
            waiting = frames.desired != frames.applied
            if event.changed {
                lastChangeDelay = delay
                longestDelay = max(delay,longestDelay)
                audit("confirmed_from_queue_ms=\(Int(delay*1000))")
            }
            pump()
        case .stop: break // handled above, including a failed final temporary frame
        case .restore:
            legacyPending = false
            resetLink()
            lastReceipt = nil
            feedback("旧版记录已核对并恢复，可以开启联动")
        }
        updateBar?()
        if stopping || done != nil {
            if phase == .running { stopWhenReady() } else { completeExit() }
        } else if phase == .running && cmd == .check { pump() }
        else if phase == .preview && shouldConnect && canStart && time >= nextUSB { submit(.start) }
    }
    private func resetLink() {
        cancelPulseTimer()
        effects = Effects()
        frames.reset()
        registry = nil
        requireMonitor = false
        shouldConnect = false
        phase = .preview
        session = nil
        stopping = false
        waiting = false
        lastPulseLevels = nil
        submittedAt = nil
    }
    func begin() {
        guard canStart else { return }
        submit(.start)
    }
    func checkDevice() {
        guard phase != .recovery else { return }
        refresh()
        submit(.check)
    }
    private func remember(_ enabled:Bool) {
        reconnect = enabled
        do { try store.rememberConnection(enabled) }
        catch { alertMessage = "无法保存下次启动的连接偏好，请检查本机存储空间。" }
    }
    func restoreLegacy() {
        guard phase == .recovery, legacyPending, action == nil, !secure else { return }
        shouldConnect = false
        remember(false)
        submit(.restore)
    }
    private func stopWhenReady() {
        guard action == nil, phase == .running else { return }
        let idle = !sleep && !screenLocked && hardwareError == nil ? Frame(config,active:[]) : nil
        submit(.stop,frame:idle)
    }
    func requestStop() {
        let cancelling = waitingForLightAccess
        shouldConnect = false
        if done == nil { remember(false) }
        endTest()
        cancelPulseTimer()
        guard phase == .running || action == .start else {
            if cancelling {
                hardwareError = nil
                feedback("已关闭联动，不会自动连接键盘")
                updateBar?()
            }
            if action != .restore { completeExit() }
            return
        }
        stopping = true
        stopWhenReady()
    }
    func prepareExit(_ handler:@escaping ()->Void) {
        done = handler
        requestStop()
    }
    private func completeExit() {
        let f = done; done = nil; f?()
    }
    func feedback(_ s:String) { lastNotice = Date(); notice = s }
    func save() {
        guard draft.valid, !screenOnly else { return }
        guard !locked else { return }
        do {
            try store.savePreferences(draft)
            config = draft
            shortcuts.lights = config
            preferenceError = false
            for o in Origin.allCases where !config.enabled.contains(o) {
                readings.sources[o,default:Detector()].accept(.disabled,at:Date())
            }
            refresh()
            if phase == .running { project(at:ProcessInfo.processInfo.systemUptime); pump() }
            feedback("设置已保存在此 Mac")
            updateBar?()
        } catch { alertMessage = "保存失败，仍沿用上次设置。请检查本机存储空间。" }
    }
    func refreshLogin() {
        guard !screenOnly else { return }
        let status = SMAppService.mainApp.status
        login = status == .enabled
        pendingLogin = status == .requiresApproval
    }
    func changeLogin(_ enabled:Bool) {
        guard !screenOnly else { return }
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
        } catch { alertMessage = "登录项未变更。请检查系统设置中的「登录项与扩展」。" }
        refreshLogin()
    }
    func privacy(_ input:Bool = false) {
        guard !screenOnly else { return }
        if !input && !DockSignals.permitted() {
            _ = DockSignals.permitted(prompt:true)
        }
        let anchor = input ? "Privacy_ListenEvent" : "Privacy_Accessibility"
        if let url = URL(string:"x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }
    func export() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Keyboard-Show-诊断.txt"
        panel.allowedContentTypes = [.plainText]
        guard panel.runModal() == .OK, let path = panel.url else { return }
        let r = lastReceipt
        let rows = [
            "Keyboard Show \(AppVersion.display) · MK870 1056 v201",
            ISO8601DateFormatter().string(from:Date()), ProcessInfo.processInfo.operatingSystemVersionString,
            "mode=\(phase) checked=\(verified) device=\(hardwareError?.rawValue ?? "ok")",
            "secure_input=\(secure) shortcuts_enabled=\(shortcuts.preferences.enabled) shortcuts_ready=\(shortcuts.ready && !secure && !screenLocked)",
            "effect=\(config.effect.rawValue) key_count=\(config.keyCount) dark_standby=\(config.darkStandby) arrows=\(config.arrowMask) column_groups=\(pulseCount)",
            "usage=\(session?.used ?? r?.used ?? 0) pictures=\(session?.pictures ?? r?.pictures ?? 0) mode_commands=\(session?.modes ?? r?.modes ?? 0)",
            "last_queue_ms=\(Int((lastChangeDelay ?? 0)*1000)) max_queue_ms=\(Int(longestDelay*1000))", stats.report
        ]
        do { try rows.joined(separator:"\n").write(to:path,atomically:true,encoding:.utf8); feedback("诊断已导出") }
        catch { alertMessage = "无法写入所选位置。" }
    }
}
