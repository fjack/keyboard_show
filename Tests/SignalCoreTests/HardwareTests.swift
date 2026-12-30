import Foundation
import MacSignals
import KeyboardHID
import SignalCore

func wireChecks() throws {
    func match(_ version:Int32 = 0x0201, page:Int32 = 1, vendor:Int32 = 0x05ac, title:String = "Gaming Keyboard") -> Bool {
        ks_matches(vendor,0x024f,version,64,page,6,"Royuan",title,"USB") != 0
    }
    check(match())
    check(!match(0x0200))
    check(!match(page:0xff00))
    check(!match(vendor:0x55))
    check(!match(title:"MK870"))
    var packet = [UInt8](repeating:0,count:64)
    packet[0] = 0x8f; packet[1] = 0x20; packet[2] = 0x04
    equal(ks_model_matches(packet,64),1)
    packet[2] = 0x05
    equal(ks_model_matches(packet,64),0)
    rejects(.ambiguous) { try MK870.check(Int32(KS_MULTIPLE)) }
    rejects(.secure) { try MK870.check(Int32(KS_SECURE)) }
    rejects(.permission) { try MK870.check(Int32(KS_DENIED)) }
    rejects(.offline) { try MK870.check(Int32(KS_DISCONNECTED)) }
    let full = Frame(Configuration(),active:Set(Origin.allCases))
    for payload in [Frame.ice, full.light] {
        equal(ks_encode_light(payload,7,&packet,64),0)
        equal(packet[0],7)
        equal(Array(packet[1...7]),payload)
        equal(packet.map(Int.init).reduce(0,+)%256,255)
    }
    check(ks_encode_light([8,2,4,7,0,0,0],7,&packet,64) != 0)
    check(ks_encode_light([13,2,4,16,0,200,200],7,&packet,64) != 0)
    for data in [Frame.factoryPicture,[UInt8](repeating:255,count:384)] {
        var received = [UInt8]()
        for page in UInt32(0)..<7 {
            equal(ks_encode_page(data,384,page,&packet,64),0)
            equal(Array(packet.prefix(8)),[12,0,128,1,UInt8(page),0,0,114-UInt8(page)])
            received += packet.dropFirst(8)
        }
        equal(Array(received.prefix(384)),data)
        check(received.suffix(8).allSatisfy{$0 == 0})
        check(ks_encode_page(data,384,7,&packet,64) != 0)
        check(ks_encode_page(data,383,3,&packet,64) != 0)
    }
    check(ks_encode_light([13,2,4,0,0,200,200],7,&packet,64) != 0)
    check(ks_encode_light([1,2,4,7,255,255,255],7,&packet,64) != 0)
    check(ks_restore_factory_picture(nil,full.light,Frame.factoryPicture,384) == KS_UNSUPPORTED)
}

final class FakeBoard: BoardIO {
    var location: UInt32 = 42
    var actual: BoardImage = .baseline
    var failRead: DeviceProblem?
    var failBefore: DeviceProblem?
    var failAfter: DeviceProblem?
    var writes = [String]()
    var levels = [[UInt8]]()
    var initialIdle = [[UInt8]]()
    func columns(from:BoardImage,dark:[UInt8]) throws {
        if let failBefore { throw failBefore }
        guard from.light == actual.light else { throw DeviceProblem.external }
        levels.append(dark)
    }
    func read() throws -> BoardImage {
        if let failRead { throw failRead }
        return actual
    }
    func light(from:BoardImage,to:[UInt8],initial:[UInt8]) throws {
        if let failBefore { throw failBefore }
        guard from == actual else { throw DeviceProblem.external }
        writes.append("mode")
        initialIdle.append(initial)
        actual = BoardImage(light:to,picture:from.picture)
        if let failAfter { throw failAfter }
    }
    func restoreFactoryPicture(from:BoardImage) throws {
        guard from.light==Frame.ice else {throw DeviceProblem.unsupported}
        if let failBefore { throw failBefore }
        guard from == actual else { throw DeviceProblem.external }
        writes.append("picture")
        actual = BoardImage(light:from.light,picture:Frame.factoryPicture)
        if let failAfter { throw failAfter }
    }
}

func continuousChecks() throws {
    let root = try tempFolder()
    defer { try? FileManager.default.removeItem(at:root) }
    let store = LocalStore(at:root)
    let board = FakeBoard()
    let date = Date()
    var session = try store.begin(on:board,now:date)
    equal(try store.session(),session)
    rejects(.pending) { _ = try store.begin(on:board,now:date+5) }
    check(board.writes.isEmpty)
    var cfg = Configuration()
    let clear = Frame(cfg,active:[])
    check(try session.display(clear,on:board,now:date,persist:store.record))
    equal(board.actual.light,[19,2,4,4,255,255,255])
    equal(board.actual.picture,Frame.factoryPicture)
    check(try !session.display(clear,on:board,now:date,persist:store.record))
    let expected = 1
    for offset in [0.0, 28800.0, 604800.0, -1.0] {
        for (i,mask) in [1,3,2,6,7,5,4,0].enumerated() {
            let now = date + offset + Double(i)*0.2
            let active = Set(Origin.allCases.enumerated().compactMap{ mask & (1 << $0.offset) != 0 ? $0.element : nil })
            let frame = Frame(cfg, active:active)
            check(try !session.display(frame,on:board,now:now,persist:store.record))
            try session.pulse(on:board,dark:frame.pulseLevels)
            equal(try store.session(),session)
            equal(session.used,expected)
            equal(board.actual.light,frame.light)
            equal(board.actual.picture,Frame.factoryPicture)
            check(try !session.display(frame,on:board,now:now,persist:store.record))
            equal(session.used,expected)
        }
    }
    equal(session.used,1)
    equal(session.pictures,0)
    equal(session.modes,1)
    let receipt = try store.restore(on:board,now:date+242)
    equal(board.actual,.baseline)
    equal(receipt.used,1)
    equal(receipt.pictures,0)
    equal(receipt.modes,2)
    equal(try store.previous(),receipt)
    equal(try store.session(),nil)
    try store.canStart()
    rejects(.inactive) { _ = try store.restore(on:board,now:date+242) }
    // Re-enable at once. Even repeated pulse changes cannot increment mode/image counters.
    session = try store.begin(on:board,now:date+242)
    rejects(.pending) { try session.pulse(on:board,dark:[0,3,3]) }
    check(try session.display(clear,on:board,now:date+242,persist:store.record))
    equal(board.actual.light,[19,2,4,4,255,255,255])
    equal(board.initialIdle.last,[3,3,3])
    equal(board.actual.picture,Frame.factoryPicture)
    let snapshot = session, writes = board.writes
    for i in 0..<4096 {
        try session.pulse(on:board,dark:[UInt8(i%4),UInt8((i/4)%4),UInt8((i/16)%4)])
    }
    equal(board.levels.count,4096+32)
    equal(snapshot,session)
    equal(try store.session(),snapshot)
    equal(writes,board.writes)
    // Changing standby is an immediate temporary command; it does not commit a mode.
    var standby = cfg
    for dark in [false,true] {
        standby.idleDark = dark
        var e = Effects()
        e.update(standby,active:[])
        check(try !session.display(e.target!,on:board,now:date+243,persist:store.record))
        try session.pulse(on:board,dark:e.next(at:0,confirmed:board.actual)!)
        equal(board.levels.last,dark ? [3,3,3] : [0,0,0])
        equal(snapshot,session)
        equal(writes,board.writes)
    }
    equal(session.pictures,0); equal(session.modes,1)
    for wrong:[UInt8] in [[],[3,3],[4,0,0],[0,3,3,3]] {
        rejects(.unsupported) { try session.pulse(on:board,dark:wrong) }
    }
    board.location = 43
    rejects(.port) { try session.pulse(on:board,dark:[3,0,0]) }
    board.location = 42
    let saved = board.actual
    board.actual = .baseline
    rejects(.external) { try session.pulse(on:board,dark:[0,0,3]) }
    board.actual = saved
    equal(try store.restore(on:board,now:date+244).pictures,0)
    equal(board.actual,.baseline)
    // Brightness changes persist a mode, never a picture.
    session = try store.begin(on:board,now:date+245)
    try session.display(Frame(cfg,active:[.codex]),on:board,now:date+246,persist:store.record)
    cfg.brightness = 2
    try session.display(Frame(cfg,active:[.wechat]),on:board,now:date+247,persist:store.record)
    equal(board.actual.light[2],2)
    equal(session.pictures,0)
    equal(session.modes,2)
    cfg.base=RGB(0xAA8800)
    try session.display(Frame(cfg,active:[]),on:board,now:date+247,persist:store.record)
    equal(session.pictures,0)
    equal(session.modes,3)
    equal(board.actual.picture,Frame.factoryPicture)
    _ = try store.restore(on:board,now:date+248)
    equal(board.actual,.baseline)
}

func interruptionChecks() throws {
    let board = FakeBoard(), now = Date()
    let active = Frame(Configuration(),active:[.codex])
    let root = try tempFolder()
    defer { try? FileManager.default.removeItem(at:root) }
    let store = LocalStore(at:root)
    board.actual = board.actual.displaying(active)
    rejects(.baseline) { _ = try store.begin(on:board,now:now) }
    board.actual = .baseline
    board.location = 0
    rejects(.port) { _ = try store.begin(on:board,now:now) }
    board.location = 42
    var session = try store.begin(on:board,now:now)
    for error in [DeviceProblem.offline,.secure,.busy,.permission] {
        board.failRead = error
        rejects(error) { try session.display(active,on:board,now:now,persist:store.record) }
    }
    board.failRead = nil
    board.location = 7
    rejects(.port) { try session.display(active,on:board,now:now,persist:store.record) }
    board.location = 42
    check(board.writes.isEmpty)
    equal(session.used,0)
    board.failAfter = .partial
    rejects(.partial) { try session.display(active,on:board,now:now,persist:store.record) }
    check(try store.session()?.intent != nil)
    equal(board.writes,["mode"])
    board.failAfter = nil
    rejects(.pending) { try session.display(active,on:board,now:now+100,persist:store.record) }
    equal(board.writes,["mode"])
    let interrupted = board.actual
    board.actual = BoardImage(light:[8,2,4,7,1,2,3],picture:board.actual.picture)
    rejects(.external) { _ = try store.restore(on:board,now:now+200) }
    equal(board.writes,["mode"])
    board.actual = interrupted
    _ = try store.restore(on:board,now:now+201)
    equal(board.writes,["mode","mode"])
    equal(board.actual,.baseline)
    let newStart = now+30000
    var next = try store.begin(on:board,now:newStart)
    rejects(.backup) { try next.display(active,on:board,now:newStart) { _ in throw DeviceProblem.backup } }
    equal(board.writes.count,2)
    var recovered = try store.session()!
    try recovered.display(active,on:board,now:newStart,persist:store.record)
    equal(board.actual,.baseline.displaying(active))
    let last = board.actual
    board.actual = BoardImage(light:last.light,picture:Array(repeating:0,count:384))
    rejects(.external) { try recovered.verify(board) }
    board.actual = last
    _ = try store.restore(on:board,now:newStart+9)
    equal(board.actual,.baseline)
    equal(Array(board.writes.suffix(2)),["mode","mode"])
    check(try store.session() == nil)
    let broken = root.appendingPathComponent("mk870-1056-v201.json")
    try Data("not-json".utf8).write(to:broken)
    rejects(.backup) { try store.canStart() }
    rejects(.backup) { _ = try store.restore(on:board,now:newStart+30000) }
}

func sessionChecks() throws {
    let root = try tempFolder()
    defer { try? FileManager.default.removeItem(at:root) }
    let store = LocalStore(at:root)
    let board = FakeBoard()
    var time = Date()
    var blocked: DeviceProblem?
    let adapter = DeviceSession(store:store,connect:{
        if let blocked { throw blocked }
        return board
    },clock:{time})
    let cfg = Configuration()
    let a = Frame(cfg,active:[.feishu])
    let b = Frame(cfg,active:[.wechat])
    equal(adapter.run(.check).problem,nil)
    check(board.writes.isEmpty)
    equal(adapter.run(.apply,frame:a).problem,.pending)
    equal(adapter.run(.start).session?.used,0)
    equal(adapter.run(.start).problem,.pending)
    blocked = .secure
    equal(adapter.run(.apply,frame:a).problem,.secure)
    blocked = .offline
    equal(adapter.run(.apply,frame:b).problem,.offline)
    check(board.writes.isEmpty)
    blocked = nil
    let applied = adapter.run(.apply,frame:b)
    check(applied.changed && applied.verified)
    equal(board.actual.picture,Frame.factoryPicture)
    equal(board.writes,["mode"])
    time += 20
    check(!adapter.run(.apply,frame:b).changed)
    equal(board.writes,["mode"])
    let newApp = DeviceSession(store:store,connect:{board},clock:{time})
    equal(newApp.run(.check).problem,.pending)
    equal(newApp.run(.apply,frame:a).problem,.pending)
    board.failRead = .secure
    equal(newApp.run(.restore).problem,.secure)
    equal(board.writes.count,1)
    board.failRead = nil
    let restored = newApp.run(.restore)
    equal(restored.receipt?.used,1)
    equal(board.actual,.baseline)
    equal(adapter.run(.apply,frame:a).problem,.pending)
    equal(board.writes.count,2)
}

func effectChecks() throws {
    var cfg = Configuration()
    cfg.idleDark = false
    var e = Effects()
    e.update(cfg,active:[])
    let bars = BoardImage.baseline.displaying(e.target!)
    let clear:[UInt8] = [0,0,0]
    equal(e.next(at:0,confirmed:.baseline),nil)
    equal(e.next(at:0,confirmed:bars),clear)
    e.delivered(clear,revision:e.revision,at:0)
    equal(e.next(at:5,confirmed:bars),nil)
    let initial = e.target
    for count in 1...3 {
        cfg.keyCount = count
        for i in 0..<8 {
            let group = Set(Origin.allCases.enumerated().compactMap { i & (1 << $0.offset) != 0 ? $0.element:nil })
            let mask = (0..<3).map { UInt8(i & (1 << $0) != 0 ? count : 0) }
            e.update(cfg,active:group)
            equal(e.target,initial)
            equal(e.flashing,mask)
            if i != 0 {
                let rev = e.revision
                equal(e.next(at:0,confirmed:bars),mask)
                e.delivered(mask,revision:rev,at:0)
                e.update(cfg,active:group)
                equal(e.revision,rev)
                equal(e.next(at:0.64,confirmed:bars),nil)
                equal(e.next(at:0.65,confirmed:bars),clear)
                e.delivered(clear,revision:rev,at:0.65)
                equal(e.next(at:1.3,confirmed:bars),mask)
            }
        }
    }
    let stale = e.revision
    e.update(cfg,active:[.codex,.wechat])
    e.delivered([3,3,3],revision:stale,at:44)
    equal(e.next(at:0,confirmed:bars),[3,0,3])
    e.update(cfg,active:[.wechat])
    equal(e.next(at:0,confirmed:bars),[0,0,3])
    e.update(cfg,active:[])
    equal(e.next(at:0,confirmed:bars),clear)
    var packet = [UInt8](repeating:0,count:64)
    for x in UInt8(0)...3 { for y in UInt8(0)...3 { for z in UInt8(0)...3 {
        equal(ks_encode_columns([x,y,z],3,&packet,64),0)
        equal(Array(packet.prefix(8)),[13,0,0,0,0,0,0,242])
        equal(Array(packet[8..<23]),[UInt8](repeating:6,count:15))
        equal(Array(packet[23...25]),[6-x,6-y,6-z])
        equal(Array(packet[26...30]),[6,6,6,6,6])
        check(packet.suffix(33).allSatisfy{$0==0})
    }}}
    check(ks_encode_columns([0,3,4],3,&packet,64) != 0)
    check(ks_encode_light([19,2,4,0,100,200,255],7,&packet,64) != 0)
    equal(ks_encode_light(bars.light,7,&packet,64),0)
    // The transport is never allowed to skip a failed check or resurrect a restored record.
    let root = try tempFolder()
    defer { try? FileManager.default.removeItem(at:root) }
    let board = FakeBoard()
    let store = LocalStore(at:root)
    let controller = DeviceSession(store:store,connect:{board})
    rejects(.pending) { try controller.pulse(clear) }
    check(controller.run(.start).verified)
    check(controller.run(.apply,frame:initial).verified)
    try controller.pulse([3,3,0])
    board.failBefore = .secure
    rejects(.secure) { try controller.pulse([3,0,0]) }
    board.failBefore = nil
    try controller.pulse([0,0,3])
    equal(board.levels,[[3,3,0],[0,0,3]])
    check(controller.run(.restore).verified)
    equal(board.actual,.baseline)
    rejects(.pending) { try controller.pulse(clear) }
    equal(board.writes,["mode","mode"])
}
