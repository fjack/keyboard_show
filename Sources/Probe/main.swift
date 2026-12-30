import Foundation
import MacSignals
import KeyboardHID
import SignalCore

let clock = ISO8601DateFormatter()
func log(_ s: String) {
    print("\(clock.string(from: Date())) \(s)")
    fflush(stdout)
}
func observe(seconds: TimeInterval) {
    let start = Date()
    var old = [Origin:Reading]()
    var lastSecure: Bool?
    var stats = Statistics()
    var signals = SignalState()
    let enabled = Set(Origin.allCases)
    repeat {
        let next = Date().addingTimeInterval(3)
        autoreleasepool {
            let s = Sample.collect(enabled)
            stats.record(s)
            signals.update(s.readings,enabled:enabled,at:s.at)
            for o in Origin.allCases where old[o] != s.readings[o] {
                log("\(o.rawValue) \(s.readings[o]?.code ?? "unknown")")
            }
            if lastSecure != s.secure { log("secure=\(s.secure)") }
            if stats.samples % 100 == 0 { log(stats.report) }
            old = s.readings
            lastSecure = s.secure
        }
        if seconds <= 0 { break }
        Thread.sleep(until:min(next,start.addingTimeInterval(seconds)))
    } while Date().timeIntervalSince(start) < seconds
    log("end " + stats.report)
}
let args = Array(CommandLine.arguments.dropFirst())
if args.isEmpty { observe(seconds:0) }
else if args.count == 2, args[0] == "--observe", let n = Int(args[1]), (1...86400).contains(n) {
    observe(seconds:Double(n))
} else if args == ["--device"] || args == ["--restore-owned"] {
    do {
        let board = try MK870()
        if args == ["--restore-owned"] {
            let receipt = try LocalStore().restore(on:board,now:Date())
            log("restored changes=\(receipt.used) picture_commands=\(receipt.pictures) mode_commands=\(receipt.modes)")
        }
        let first = try board.read()
        let same = try board.read() == first
        log("USB 1056 v201 port_detected=\(board.location != 0) mode=\(first.light[0]) ice=\(first.light == Frame.ice) original_picture=\(first.picture == Frame.factoryPicture) repeat_matches=\(same)")
    } catch let problem as DeviceProblem {
        log("device=\(problem.rawValue)")
        exit(1)
    } catch {
        log("device=error")
        exit(1)
    }
} else {
    print("ks-probe [--observe SECONDS | --device | --restore-owned]")
    exit(2)
}
