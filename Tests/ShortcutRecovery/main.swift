import Foundation
import KeyboardHID
import MacSignals
import SignalCore

// Compiled only with the real ShortcutController in the offline test executable.
// These local stand-ins shadow the imported mapping and HID routines. No events
// are delivered, no apps launched and no system keys remapped.
private enum Device {
    static var protected = false
    static var online = true
    static var denied = false
    static var listening = false
    static var attempts = 0
    static var clients = 0
    static var opens = 0
    static var installError: ShortcutMappingIssue?
    static var verifyError: ShortcutMappingIssue?
    static var cleanupError: ShortcutMappingIssue?
}
final class ShortcutMapping {
    init(store:LocalStore) { Device.clients += 1 }
    func install(location:UInt32, for keys:Set<LaunchKey>) throws {
        precondition(!Device.protected && Device.listening && !keys.isEmpty)
        Device.attempts += 1
        if let error = Device.installError { throw error }
    }
    func verify() throws {
        precondition(!Device.protected && Device.listening)
        if let error = Device.verifyError { throw error }
    }
    func restore() throws {
        precondition(!Device.protected && !Device.listening)
        if let error = Device.cleanupError { throw error }
    }
}
@_cdecl("ks_secure") func ks_secure() -> Int32 { Device.protected ? 1 : 0 }
func ks_shortcut_check(_ watcher:OpaquePointer?) -> Int32 {
    precondition(!Device.protected && Device.listening)
    return Int32(Device.online ? KS_OK : KS_DISCONNECTED)
}
func ks_shortcut_location(_ watcher:OpaquePointer?) -> UInt32 { 1 }
func ks_shortcut_open(_ out: UnsafeMutablePointer<OpaquePointer?>?, _ callback:ks_shortcut_handler?,
                      _ context:UnsafeMutableRawPointer?) -> Int32 {
    precondition(!Device.protected && !Device.listening)
    Device.opens += 1
    if Device.denied { return Int32(KS_DENIED) }
    if !Device.online { return Int32(KS_DISCONNECTED) }
    Device.listening = true
    out?.pointee = OpaquePointer(bitPattern:1)
    return Int32(KS_OK)
}
func ks_shortcut_close(_ watcher:OpaquePointer?) {
    precondition(Device.listening)
    Device.listening = false
}
func ks_shortcut_protect(_ watcher:OpaquePointer?, _ blocked:Int32) {}

@MainActor func run() throws -> Bool {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at:folder) }
    let store = LocalStore(at:folder)
    var prefs = LaunchPreferences()
    prefs.enabled = true
    try store.saveLaunchPreferences(prefs)
    var now:TimeInterval = 1
    let controller = ShortcutController(store:store,snapshot:false,uptime:{ now })
    func advance(_ seconds:TimeInterval) {
        now += seconds
        controller.check(secure:Device.protected)
    }
    controller.start(lights:Configuration())
    precondition(controller.ready && Device.attempts == 1)
    for fault in [ShortcutMappingIssue.service, .rejected, .changed] {
        controller.suspend()
        Device.installError = fault
        controller.wake()
        precondition(!controller.ready && !Device.listening)
        let last = Device.clients
        Device.installError = nil
        advance(2)
        precondition(!controller.ready && Device.clients == last)
        advance(1)
        guard controller.ready, Device.clients > last, controller.issue.isEmpty, !controller.needsRetry else {
            print("FAIL  shortcut did not reconnect automatically after transient \(fault): \(controller.status)")
            return false
        }
    }
    // A listener disconnects. On return the USB device opens before the
    // brightness service is ready. The timer must back off without user input.
    Device.online = false
    advance(3)
    precondition(!controller.ready && !Device.listening)
    Device.online = true
    Device.installError = .service
    advance(3)
    for delay:TimeInterval in [3,6,12,24,30,30] {
        let last = Device.opens
        advance(delay-1)
        precondition(Device.opens == last && !controller.ready)
        advance(1)
        precondition(Device.opens == last+1 && !Device.listening)
    }
    Device.installError = nil
    Device.protected = true
    let paused = Device.opens
    advance(60)
    controller.retry()
    precondition(Device.opens == paused)
    Device.protected = false
    advance(1)
    precondition(controller.ready && !controller.needsRetry)

    // A failed cleanup must complete first, and sleep blocks all opens.
    Device.cleanupError = .rejected
    controller.suspend()
    advance(60)
    precondition(!Device.listening && controller.needsRetry)
    let beforeCleanup = Device.opens
    controller.wake()
    precondition(Device.opens == beforeCleanup)
    Device.cleanupError = nil
    advance(6)
    precondition(controller.ready && Device.listening)

    for permanent in [ShortcutMappingIssue.conflict, .recovery] {
        controller.suspend()
        Device.installError = permanent
        controller.wake()
        Device.installError = nil
        let last = Device.opens
        advance(600)
        controller.wake()
        precondition(Device.opens == last && !controller.ready && controller.needsRetry)
        controller.retry()
        precondition(controller.ready)
    }
    controller.beginTest()
    Device.verifyError = .service
    advance(3)
    precondition(!controller.ready && !controller.testing && !Device.listening)
    Device.verifyError = nil
    advance(3)
    precondition(controller.ready && !controller.needsRetry)
    controller.suspend()
    Device.verifyError = .changed
    controller.wake()
    precondition(!controller.ready && !Device.listening)
    Device.verifyError = nil
    advance(3)
    precondition(controller.ready && !controller.needsRetry)
    for cleanup in [nil, ShortcutMappingIssue.rejected] {
        Device.verifyError = .changed
        Device.cleanupError = cleanup
        advance(3)
        Device.verifyError = nil
        controller.suspend()
        Device.cleanupError = nil
        controller.wake()
        advance(600)
        guard !controller.ready && !Device.listening && controller.needsRetry else {
            print("FAIL  existing external mapping change was overridden after cleanup")
            return false
        }
        controller.retry()
        precondition(controller.ready)
    }
    controller.suspend()
    Device.denied = true
    controller.wake()
    Device.denied = false
    advance(600)
    precondition(!controller.ready && controller.needsRetry)
    controller.retry()
    precondition(controller.ready)

    // Advance the real timer checks through a day of simulated uptime, with
    // 96 reconnects while the brightness service is briefly unavailable.
    for cycle in 1...96 {
        for _ in 1...297 { advance(3); precondition(controller.ready) }
        Device.online = false
        advance(3)
        precondition(!controller.ready && !Device.listening)
        Device.online = true
        Device.installError = cycle.isMultiple(of:2) ? .service : .rejected
        advance(3)
        precondition(!controller.ready && !Device.listening)
        Device.installError = nil
        advance(3)
        precondition(controller.ready && Device.listening && !controller.needsRetry)
    }
    print("PASS  24 simulated hours, 96 reconnects without user action")

    // Turning off the feature or quitting must cancel scheduled reconnects.
    controller.suspend()
    Device.installError = .rejected
    controller.wake()
    Device.installError = nil
    prefs.enabled = false
    controller.save(prefs)
    let disabled = Device.opens
    advance(120)
    precondition(!controller.ready && !controller.needsRetry && Device.opens == disabled)
    prefs.enabled = true
    Device.installError = .service
    controller.save(prefs)
    precondition(controller.needsRetry)
    controller.shutdown()
    Device.installError = nil
    advance(60)
    precondition(!controller.ready && !Device.listening && Device.opens == disabled+1)
    print("PASS  shortcut reconnect, backoff, suspend, protection, cleanup, conflict, denial and shutdown")
    return true
}
if try !MainActor.assumeIsolated({ try run() }) { exit(1) }
