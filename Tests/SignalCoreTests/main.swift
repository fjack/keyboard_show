import Foundation
import SignalCore

private var count = 0
private var failures = 0
func check(_ ok: Bool, file: StaticString = #fileID, line: UInt = #line) {
    count += 1
    if !ok {
        failures += 1
        print("FAIL \(file):\(line)")
    }
}
func equal<V: Equatable>(_ a:V,_ b:V, file: StaticString = #fileID, line: UInt = #line) {
    check(a == b,file:file,line:line)
}
func rejects(_ problem: DeviceProblem, file: StaticString = #fileID, line: UInt = #line, _ action: () throws -> Void) {
    do { try action(); check(false,file:file,line:line) }
    catch { check((error as? DeviceProblem) == problem,file:file,line:line) }
}
func scenario(_ label:String, _ body:() throws -> Void) {
    let n = failures
    let before = count
    do { try body() } catch { failures += 1; print("unexpected \(error)") }
    print("\(failures == n ? "PASS" : "FAIL")  \(label)  (\(count-before))")
}
func tempFolder() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory:true)
    try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
    return folder
}

scenario("three launch keys, independent bindings, held keys, mapping recovery") { try launchChecks() }
scenario("all arrow configurations, shared column constraints and 87-key preview parity") { try arrowChecks() }
scenario("arrow standby, alert overlap, 44 temporary groups, no picture writes") { try arrowSessionChecks() }
scenario("87 coordinates") { FrameTests().testCoordinates() }
scenario("8 frames, 24 directed transitions") { FrameTests().testAllFramesAndTransitions() }
scenario("pure white, hardware-backed preview and timing") { try previewChecks() }
scenario("nine idle keys off, actual and simulated pulses, remaps, clearing") { try standbyChecks() }
scenario("preferences, exchange, legacy migration, disabled, persistence") { try configChecks() }
scenario("4,608 frames and 589,824 matrix slots, all assignments, filters and levels") { try matrixChecks() }
scenario("simultaneous missing processes, recovery, confirmed exit and clear") { closureChecks() }
scenario("v1 settings migration, no colour overrides, legacy recovery only") { try migrationChecks() }
scenario("badges, unknown grace, aggregation, queue x100") { signalChecks() }
scenario("continuous blinking, multi-source changes and temporary packets") { try effectChecks() }
scenario("HID identity whitelist and exact 7-page wire layout") { try wireChecks() }
scenario("unlimited updates, immediate reconnect, 4096 temporary frames and no rollback") { try continuousChecks() }
scenario("interruptions, wrong device, manual changes, crash recovery") { try interruptionChecks() }
scenario("start on any preset, cross-bank reads, standby-only stop and restart") { try presetChecks() }
scenario("protected input, colour change deferred, three independent live reminders") { try protectedLightingChecks() }
scenario("cold launch, secure input, unplug, reconnect and release") { try sessionChecks() }
scenario("read-only Codex projection with synthetic databases") { try codexChecks() }
print("\(count) assertions / \(failures) failures")
exit(failures == 0 ? 0 : 1)
