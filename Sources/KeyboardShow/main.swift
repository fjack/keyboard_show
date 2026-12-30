import AppKit
import SwiftUI
import SignalCore

@MainActor final class Application: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private var bar: NSStatusItem?
    private let menu = NSMenu()
    private var window: NSWindow?
    private var model: ShowModel!
    private var started = false
    private var quitting = false
    private let args = Array(CommandLine.arguments.dropFirst())

    func applicationDidFinishLaunching(_ notification: Notification) {
        if args.first == "--snapshot", args.count == 2 {
            capture(folder:URL(fileURLWithPath:args[1],isDirectory:true))
            return
        }
        let validating = args.contains("--validate")
        model = ShowModel(validation:validating)
        setupEditMenu()
        bar = NSStatusBar.system.statusItem(withLength:34)
        menu.delegate = self
        bar?.menu = menu
        model.updateBar = { [weak self] in self?.updateBar() }
        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(self,selector:#selector(suspendSystem),name:NSWorkspace.willSleepNotification,object:nil)
        nc.addObserver(self,selector:#selector(resumeSystem),name:NSWorkspace.didWakeNotification,object:nil)
        nc.addObserver(self,selector:#selector(suspendSystem),name:NSWorkspace.sessionDidResignActiveNotification,object:nil)
        nc.addObserver(self,selector:#selector(resumeSystem),name:NSWorkspace.sessionDidBecomeActiveNotification,object:nil)
        updateBar()
        model.start()
        started = true
        if validating && !model.reconnect {
            // The validation flag adds a read-only check and aggregate counters.
            DispatchQueue.main.asyncAfter(deadline:.now()+2) { [weak self] in self?.model.checkDevice() }
        }
        let event = NSAppleEventManager.shared().currentAppleEvent
        let login = event?.paramDescriptor(forKeyword:keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        if !login && !args.contains("--background") { show() }
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool) -> Bool {
        if started { show() }
        return true
    }
    func applicationWillTerminate(_ notification:Notification) {
        if started {model.shortcuts.shutdown()}
    }
    func windowWillClose(_ notification:Notification) {
        if started {model.shortcuts.endTest()}
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication) -> Bool { false }
    func applicationShouldTerminate(_ sender:NSApplication) -> NSApplication.TerminateReply {
        guard started else { return .terminateNow }
        guard model.phase == .running || model.action == .start || model.action == .restore else { return .terminateNow }
        if quitting { return .terminateLater }
        quitting = true
        model.shortcuts.suspend()
        DispatchQueue.main.async { [weak self] in
            self?.model.prepareExit { [weak self] safe in
                self?.quitting = false
                if safe { sender.reply(toApplicationShouldTerminate:true); return }
                let note = NSAlert()
                note.messageText = "还没有恢复键盘灯光"
                note.informativeText = "请检查键盘连接及安全输入。现在退出会保留恢复记录，下次启动可在设备自检中核对并恢复。"
                note.addButton(withTitle:"继续运行")
                note.addButton(withTitle:"保留记录并退出")
                let leave=note.runModal() == .alertSecondButtonReturn
                if !leave {self?.model.shortcuts.wake()}
                sender.reply(toApplicationShouldTerminate:leave)
            }
        }
        return .terminateLater
    }
    private func setupEditMenu() {
        let top = NSMenu()
        let quick = NSMenu()
        let root = NSMenuItem()
        top.addItem(root)
        root.submenu = quick
        quick.addItem(withTitle:"关闭设置窗口",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        quick.addItem(withTitle:"退出 Keyboard Show",action:#selector(quit),keyEquivalent:"q").target = self
        let edit = NSMenu(title:"编辑")
        let item = NSMenuItem()
        top.addItem(item)
        item.submenu = edit
        edit.addItem(withTitle:"剪切",action:#selector(NSText.cut(_:)),keyEquivalent:"x")
        edit.addItem(withTitle:"复制",action:#selector(NSText.copy(_:)),keyEquivalent:"c")
        edit.addItem(withTitle:"粘贴",action:#selector(NSText.paste(_:)),keyEquivalent:"v")
        edit.addItem(withTitle:"全选",action:#selector(NSText.selectAll(_:)),keyEquivalent:"a")
        NSApp.mainMenu = top
    }
    private func buildWindow() -> NSWindow {
        let panel = NSWindow(contentRect:NSRect(origin:.zero,size:AppView.size),
                             styleMask:[.titled,.closable,.miniaturizable,.fullSizeContentView],
                             backing:.buffered,defer:false)
        panel.title = "Keyboard Show"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.titlebarSeparatorStyle = .none
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        panel.appearance = NSAppearance(named:.aqua)
        panel.backgroundColor = NSColor(Color.page)
        let host = NSHostingView(rootView:AppView(model:model).ignoresSafeArea())
        host.sizingOptions = []
        host.frame = NSRect(origin:.zero,size:AppView.size)
        panel.contentView = host
        panel.setFrame(NSRect(origin:panel.frame.origin,size:AppView.size),display:false)
        panel.delegate = self
        panel.center()
        return panel
    }
    @objc func show() {
        if window == nil { window = buildWindow() }
        model.refreshLogin()
        NSApp.activate(ignoringOtherApps:true)
        window?.makeKeyAndOrderFront(nil)
    }
    @objc private func launchSettings() {model.screen = .shortcuts; show()}
    @objc private func diagnostics() { model.screen = .diagnostics; show() }
    @objc private func suspendSystem() { model.suspend() }
    @objc private func resumeSystem() { model.wake() }
    @objc private func connectKeyboard() { model.begin() }
    @objc private func testColumns() { model.toggleTest() }
    @objc private func stop() { model.requestStop() }
    @objc private func quit() { NSApp.terminate(nil) }

    private func updateBar() {
        guard let button = bar?.button else { return }
        let lights = model.liveSet
        let spec = model.config
        let warning = model.phase == .recovery
        let icon = NSImage(size:NSSize(width:27,height:17),flipped:false) { _ in
            for (i,slot) in KeyPosition.supported.enumerated() {
                let o = spec.rules.first(where:{$0.value.position==slot})!.key
                let on = lights.contains(o)
                let rect = NSRect(x:CGFloat(i)*9.5+0.6,y:3.1,width:6.8,height:10.8)
                let box = NSBezierPath(roundedRect:rect,xRadius:2,yRadius:2)
                if on {
                    NSColor.black.setFill()
                    box.fill()
                } else {
                    NSColor.black.setStroke()
                    box.lineWidth = 1.3
                    box.stroke()
                }
            }
            if warning {
                NSColor.black.setFill()
                NSBezierPath(ovalIn:NSRect(x:12,y:0,width:3,height:2.5)).fill()
            }
            return true
        }
        icon.isTemplate = true
        button.image = icon
        let state = Origin.allCases.map { o in "\(o.name) " + (model.readings.sources[o]?.reading.label(o) ?? "检查中") }
        button.toolTip = (["Keyboard Show · " + model.statusTitle] + state).joined(separator:"\n")
        button.setAccessibilityLabel("Keyboard Show")
    }
    func menuNeedsUpdate(_ menu:NSMenu) {
        menu.removeAllItems()
        func add(_ text:String,_ action:Selector? = nil,_ shortcut:String = "") -> NSMenuItem {
            let item = NSMenuItem(title:text,action:action,keyEquivalent:shortcut)
            item.target = self
            item.isEnabled = action != nil
            menu.addItem(item)
            return item
        }
        _ = add("Keyboard Show  by xiaoxin   ·   " + model.statusTitle)
        let effect = "单色闪烁 " + model.config.base.hex
        _ = add("\(effect)   ·   每列 \(model.config.keyCount) 键")
        _ = add(model.config.darkStandby ? "右上九键待机熄灭" : "右上九键待机常亮")
        menu.addItem(.separator())
        for o in Origin.allCases {
            let state = model.readings.sources[o]?.reading.label(o) ?? "检查中"
            let spec = model.config.rules[o]!
            let item = add("\(o.name)    \(state)    ·    \(model.config.names(spec.position))",#selector(show))
            item.image=NSImage(systemSymbolName:model.liveSet.contains(o) ? "circle.fill" : "circle",accessibilityDescription:state)
        }
        menu.addItem(.separator())
        _ = add("打开设置…",#selector(show),",")
        _ = add("按键启动…",#selector(launchSettings))
        _ = add("设备自检…",#selector(diagnostics))
        if model.canStart { _ = add("开启键盘联动",#selector(connectKeyboard)) }
        if model.canTest || model.testing != nil {
            _ = add(model.testing == nil ? "三列试灯" : "结束试灯",#selector(testColumns))
        }
        if model.session != nil { _ = add("关闭联动并恢复",#selector(stop)) }
        menu.addItem(.separator())
        _ = add(model.phase == .running ? "恢复灯光并退出" : "退出 Keyboard Show",#selector(quit),"q")
    }

    // Offline, deterministic UI evidence. No settings, application signals, or HID.
    private func capture(folder:URL) {
        do { try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true) }
        catch { exit(2) }
        model = ShowModel(snapshot:true)
        window = buildWindow()
        var index = 0
        let pages:[(Screen,Bool,String)] = [(.lights,false,"live"),(.lights,true,"simulation"),
            (.lights,true,"idle"),(.shortcuts,false,"shortcuts"),(.settings,false,"settings"),(.diagnostics,false,"device"),
            (.lights,false,"arrows")]
        func next() {
            if index >= pages.count { exit(0) }
            let current = pages[index]
            model.screen = current.0
            model.simulation = current.1
            if current.2 == "arrows" {
                model.previewIdle()
                model.draft.setArrows(on:false)
            }
            if current.1 { model.simulated = current.2 == "idle" ? [] : Set(Origin.allCases) }
            DispatchQueue.main.asyncAfter(deadline:.now()+0.35) { [self] in
                guard let v = window?.contentView else { exit(3) }
                v.layoutSubtreeIfNeeded()
                v.displayIfNeeded()
                let rect = v.bounds
                guard let bitmap = v.bitmapImageRepForCachingDisplay(in:rect) else { exit(4) }
                v.cacheDisplay(in:rect,to:bitmap)
                guard let bytes = bitmap.representation(using:.png,properties:[:]) else { exit(5) }
                do { try bytes.write(to:folder.appendingPathComponent(current.2+".png")) }
                catch { exit(6) }
                index += 1
                next()
            }
        }
        next()
    }
}

MainActor.assumeIsolated {
    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)
    let delegate = Application()
    application.delegate = delegate
    withExtendedLifetime(delegate) { application.run() }
}
