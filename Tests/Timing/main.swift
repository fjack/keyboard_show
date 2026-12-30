// Approximate wall-clock timing of the real session engine with an in-memory
// keyboard. No USB handles or device enumeration. Only the test journal uses disk.
import Foundation
import SignalCore
import MacSignals

private func uptime() -> Double { ProcessInfo.processInfo.systemUptime }
private func delay(_ ms:UInt32) { usleep(ms*1000) }
private final class TimedBoard:BoardIO {
    let location:UInt32 = 100
    var state:BoardImage = .baseline
    var samples=0
    func read() throws -> BoardImage {
        delay(50)
        for _ in 0..<6 {delay(50);delay(25)}
        delay(50)
        return state
    }
    func columns(from:BoardImage,dark:[UInt8]) throws {
        precondition(state==from && ColumnLevels.valid(dark))
        delay(50);delay(75);samples+=1
    }
    func restoreFactoryPicture(from:BoardImage) throws {
        preconditionFailure("No legacy record exists. A picture write was unexpected.")
    }
    func light(from:BoardImage,to:[UInt8],initial:[UInt8]) throws {
        guard try read() == from else {throw DeviceProblem.external}
        delay(50);delay(50)
        delay(to[0]==19 ? 2400 : 1600);delay(50)
        state = BoardImage(light:to,picture:from.picture)
        if to[0]==19 {try columns(from:state,dark:initial)}
    }
}
private func measure() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
    defer {try? FileManager.default.removeItem(at:folder)}
    let board=TimedBoard()
    let session=DeviceSession(store:LocalStore(at:folder),connect:{delay(50);return board})
    let start=session.run(.start)
    precondition(start.verified)
    var cfg=Configuration()
    let mode=session.run(.apply,frame:Frame(cfg,active:[]))
    precondition(mode.verified && mode.changed)
    print("OFFLINE begin_ms",Int(start.duration*1000),"enter_ms",Int(mode.duration*1000))
    for (name,group) in [("first",[Origin.codex]),("overlap",[.feishu,.codex]),("partial",[.feishu]),("clear",[]),("arrowsOff",[])] {
        if name=="arrowsOff" {cfg.setArrows(on:false)}
        let frame=Frame(cfg,active:Set(group))
        let t=uptime()
        try session.pulse(frame.pulseLevels)
        print("OFFLINE",name,"group_ms",Int((uptime()-t)*1000))
    }
    let stopped=session.run(.stop,frame:Frame(cfg,active:[]))
    precondition(stopped.verified && board.state.isReminder && stopped.receipt?.pictures == 0)
    precondition(stopped.receipt?.modes == 1 && board.samples==6)
    print("OFFLINE stop_ms",Int(stopped.duration*1000),"pictures=0 modes=1 groups=5+1")
}
try measure()
