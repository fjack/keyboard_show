import Foundation
import SignalCore
import MacSignals
import KeyboardHID

func presetChecks() throws {
    let root=try tempFolder()
    defer {try? FileManager.default.removeItem(at:root)}
    let store=LocalStore(at:root)
    let board=FakeBoard()
    let bank0 = [UInt8](repeating:27,count:384)
    let bank1 = [UInt8](repeating:93,count:384)
    let bank2 = [UInt8](repeating:177,count:384)
    let banks = [bank0,bank1,bank2,[]]
    var cfg=Configuration()
    cfg.setArrows(on:false)
    let frame=Frame(cfg,active:[.codex,.wechat])
    let device=DeviceSession(store:store,connect:{board})
    let supportedOptions:[Int:Int]=[4:3,7:1,11:1,12:1,13:2,15:1,17:2,19:1]
    var cases=0
    for mode in 0...19 {
        for option in 0...(supportedOptions[mode] ?? 0) {
            for (speed,brightness) in [(0,0),(2,3),(4,4)] {
                let params:[UInt8]=[UInt8(mode),UInt8(speed),UInt8(brightness),UInt8(option*16+7),255,69,245]
                let before=BoardImage(light:params,picture:banks[option])
                board.actual=before
                board.writes=[]
                board.levels=[]
                // The hardware changes the address used for a read, never the
                // stored contents of any of the three pictures.
                board.afterLight = { [unowned board] in
                    board.actual=BoardImage(light:board.actual.light,picture:bank0)
                }
                check(device.run(.check).verified)
                equal(board.actual,before)
                check(device.run(.start).verified)
                check(board.writes.isEmpty)
                let enter=device.run(.apply,frame:frame)
                check(enter.changed && enter.verified)
                equal(board.actual.picture,bank0)
                equal(board.actual.light,frame.light)
                check(device.run(.monitor).verified)
                try device.pulse(frame.pulseLevels)
                let stopped=device.run(.stop,frame:frame)
                check(stopped.changed && stopped.verified)
                equal(stopped.receipt?.pictures,0)
                equal(stopped.receipt?.modes,1)
                equal(board.levels,[frame.pulseLevels,frame.idleLevels])
                equal(board.actual.light,frame.light)
                equal(board.writes,["mode"])
                equal(try store.legacySession(),nil)
                // Immediate restart reuses the mode, including when no light
                // change is necessary and there is nothing to do on stop.
                check(device.run(.start).verified)
                let again=device.run(.apply,frame:frame)
                check(!again.changed && again.verified)
                try device.pulse(frame.idleLevels)
                let count=board.levels.count
                let end=device.run(.stop,frame:frame)
                check(!end.changed && end.verified)
                equal(end.receipt?.modes,0)
                equal(board.levels.count,count)
                equal(board.writes,["mode"])
                equal(ks_light_set(nil,params,frame.light,7,frame.idleLevels,3),Int32(KS_DISCONNECTED))
                equal(ks_light_set(nil,frame.light,params,7,nil,0),Int32(KS_UNSUPPORTED))
                cases+=1
            }
        }
    }
    equal(cases,96)
    let preset=BoardImage(light:[15,4,4,0x17,255,69,245],picture:bank1)
    board.writes=[]
    board.actual=preset
    check(device.run(.start).verified)
    check(device.run(.stop,frame:frame).verified)
    check(board.writes.isEmpty)
    equal(board.actual,preset)
    // Do not assume that a new bank is stable until it has been read twice.
    var count=0
    board.onRead = { [unowned board] in
        if board.actual.isReminder {
            count+=1
            if count==2 {board.actual=BoardImage(light:frame.light,picture:bank2)}
        }
    }
    check(device.run(.start).verified)
    equal(device.run(.apply,frame:frame).problem,.unverified)
    equal(board.writes,["mode"])
    check(device.run(.stop,frame:frame).verified)
    board.onRead = nil
    // A new Fn preset must survive an in-flight blink and closing the app.
    board.actual=BoardImage(light:frame.light,picture:bank0)
    check(device.run(.start).verified)
    try device.pulse(frame.pulseLevels)
    board.actual=preset
    let before=board.levels
    equal(device.run(.stop,frame:frame).problem,.external)
    equal(board.levels,before)
    equal(board.actual,preset)
    equal(board.writes,["mode"])
    check(device.run(.start).verified)
    check(device.run(.apply,frame:frame).changed)
    board.actual=preset
    equal(device.run(.monitor).problem,.external)
    check(device.run(.start).verified)
    check(device.run(.stop).verified)
    equal(board.actual,preset)
    // Malformed data fails closed, without creating a journal or sending.
    for (params,image):([UInt8],[UInt8]) in [
        ([],bank0), ([20,2,4,4,1,2,3],bank0),([19,7,4,4,1,2,3],bank0),
        ([4,0,7,0,0,0,0],bank0),([5,2,4,0x57,0,0,0],bank0),
        ([4,2,4,0x37,1,2,3],bank0),(preset.light,[]),(preset.light,[1,2,3])] {
        board.actual=BoardImage(light:params,picture:image)
        equal(device.run(.check).problem,.unexpected)
        equal(device.run(.start).problem,.unexpected)
    }
    equal(board.writes,["mode","mode"])
    equal(try store.legacySession(),nil)
    equal(try store.previous(),nil)
    equal(try FileManager.default.contentsOfDirectory(atPath:root.path),["lighting.lock"])
}

func protectedLightingChecks() throws {
    let root=try tempFolder()
    defer {try? FileManager.default.removeItem(at:root)}
    let board=FakeBoard()
    let controller=DeviceSession(store:LocalStore(at:root),connect:{board})
    let cfg=Configuration()
    let light=Frame(cfg,active:[]).light
    let live=BoardImage(light:light,picture:[UInt8](repeating:34,count:384))
    board.actual=live
    check(controller.run(.start).verified)
    var pending=cfg
    pending.base=RGB(0xFFD301)
    pending.brightness=2
    pending.setArrows(on:false)
    pending.tempo = .brisk
    let display=pending.forDisplay(confirmed:live,secureInput:true)
    equal(display.base,cfg.base)
    equal(display.brightness,cfg.brightness)
    equal(display.tempo,pending.tempo)
    equal(display.idleLevels,pending.idleLevels)
    equal(pending.forDisplay(confirmed:live,secureInput:false),pending)
    equal(pending.forDisplay(confirmed:nil,secureInput:true),pending)
    equal(pending.forDisplay(confirmed:.baseline,secureInput:true),pending)
    let states:[Set<Origin>] = [[],[.codex],[.codex,.feishu],Set(Origin.allCases),[.wechat,.feishu],[.wechat],[]]
    var effects=Effects()
    var tick:TimeInterval=0
    for sources in states {
        effects.update(display,active:sources)
        let target=Frame(display,active:sources)
        for n in 0..<(sources.isEmpty ? 1:6) {
            let levels = effects.next(at:tick,confirmed:live)
            equal(levels, n.isMultiple(of:2) && !sources.isEmpty ? target.pulseLevels : target.idleLevels)
            guard let levels else {continue}
            try controller.pulse(levels)
            effects.delivered(levels,revision:effects.revision,at:tick)
            tick+=1
        }
    }
    equal(board.levels.count,32)
    equal(board.actual,live)
    check(board.writes.isEmpty)
    let off=controller.run(.stop,frame:Frame(pending,active:[]))
    check(off.verified && !off.changed)
    equal(off.receipt?.pictures,0)
    equal(off.receipt?.modes,0)
    check(board.writes.isEmpty)
}
