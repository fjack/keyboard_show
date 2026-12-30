import Foundation
import SignalCore
import MacSignals
import KeyboardHID

func previewChecks() throws {
    var cfg = Configuration()
    equal(cfg.base.hex,"#FFFFFF")
    equal(cfg.effect,.blink)
    check(cfg.darkStandby)
    cfg.idleDark = false
    equal(Frame.ice,[1,2,4,7,102,217,255])
    equal(BoardImage.baseline.light,Frame.ice)
    let defaults = Frame(cfg,active:[])
    let confirmed = BoardImage.baseline.displaying(defaults)
    equal(confirmed.light,[19,2,4,4,255,255,255])
    var packet = [UInt8](repeating:0,count:64)
    equal(ks_encode_light(confirmed.light,7,&packet,64),0)
    equal(Array(packet.prefix(8)),[7,19,2,4,4,255,255,255])
    equal(packet.map(Int.init).reduce(0,+)%256,255)
    var queue = FrameQueue()
    queue.reset()
    queue.update(defaults,at:0)
    equal(queue.begin(at:1,allowed:true),defaults)
    for x in UInt8(0)...3 { for y in UInt8(0)...3 { for z in UInt8(0)...3 {
        let dark = [x,y,z]
        let screen = LightPreview(confirmed:confirmed,active:defaults,levels:dark)!
        equal(screen.dark.count,Int(x+y+z))
        check(KeyPosition.all.allSatisfy { key in
            if let i = KeyPosition.supported.firstIndex(where:{ (0...2).contains(key.id - $0) }),
               key.id - KeyPosition.supported[i] < Int(dark[i]) {
                return screen.color(key.id) == RGB(0)
            }
            return screen.color(key.id) == .white
        })
    }}}
    for bad:[UInt8] in [[],[0],[0,0,4],[1,2,3,1]] {
        equal(LightPreview(confirmed:confirmed,active:defaults,levels:bad),nil)
    }
    let sources = Set(Origin.allCases)
    let active = Frame(cfg,active:sources)
    let clear = LightPreview(confirmed:confirmed,active:active,levels:[0,0,0])!
    let dark = LightPreview(confirmed:confirmed,active:active,levels:[3,3,3])!
    equal(clear,LightPreview(draft:active,step:1))
    equal(dark,LightPreview(draft:active,step:2))
    for step in 0...8 {
        equal(LightPreview(draft:active,step:step),step.isMultiple(of:2) ? dark : clear)
    }
    let baseline = LightPreview(confirmed:.baseline,active:active,levels:[3,3,3])!
    equal(baseline.color(84),.ice)
    equal(baseline.highlighted,[])
    let root = try tempFolder()
    defer { try? FileManager.default.removeItem(at:root) }
    let local = LocalStore(at:root)
    equal(try local.preferences().base,.white)
    cfg.base = RGB(0xF5FAFB)
    try local.savePreferences(cfg)
    equal(try local.preferences().base,RGB(0xF5FAFB))
}

func standbyChecks() throws {
    var cfg = Configuration()
    let idle:[UInt8] = [3,3,3]
    let region = Set(KeyPosition.reminders)
    let main = KeyPosition.all.filter { !region.contains($0.id) }
    equal(main.count,78)
    equal(main.filter { ["←","↑","↓","→"].contains($0.name) }.count,4)
    let empty = Frame(cfg,active:[])
    let board = BoardImage.baseline.displaying(empty)
    let standby = LightPreview(confirmed:board,active:empty,levels:nil)!
    equal(standby.dark,region)
    equal(standby,LightPreview(draft:empty,step:0))
    equal(standby,LightPreview(draft:empty,step:1))
    let origins = Origin.allCases
    var count = 0, valid = true
    func group(_ mask:Int) -> Set<Origin> {
        Set(origins.enumerated().compactMap { mask & (1 << $0.offset) == 0 ? nil : $0.element })
    }
    let slots = KeyPosition.supported
    for a in slots { for b in slots where a != b {
        cfg.move(.codex,to:a)
        cfg.move(.feishu,to:b)
        for height in 1...3 { for enabled in 0..<8 {
            cfg.keyCount = height
            for o in origins { cfg.rules[o]?.enabled = group(enabled).contains(o) }
            for mask in 0..<8 {
                let active = group(mask)
                let expected = active.intersection(group(enabled))
                var levels = idle
                var lit = Set<Int>()
                for o in expected {
                    let pos = cfg.rules[o]!.position
                    levels[slots.firstIndex(of:pos)!] -= UInt8(height)
                    lit.formUnion((pos+3-height)..<(pos+3))
                }
                let frame = Frame(cfg,active:active)
                var effects = Effects()
                effects.update(cfg,active:active)
                let target = effects.target!
                valid = valid && target.light == board.light && target.lit.isEmpty
                valid = valid && effects.next(at:0,confirmed:board) == levels
                valid = valid && effects.idleLevels == idle && effects.isBlinking == !expected.isEmpty
                effects.delivered(levels,revision:effects.revision,at:0)
                let screen = LightPreview(confirmed:board,active:frame,levels:levels)!
                valid = valid && screen == LightPreview(draft:frame,step:0)
                valid = valid && screen.dark == region.subtracting(lit)
                valid = valid && screen.highlighted == lit && main.allSatisfy { screen.color($0.id) == .white }
                valid = valid && effects.next(at:0.64,confirmed:board) == nil
                valid = valid && effects.next(at:0.65,confirmed:board) == (lit.isEmpty ? nil : idle)
                let off = LightPreview(confirmed:board,active:frame,levels:idle)!
                valid = valid && off.dark == region && off == LightPreview(draft:frame,step:1)
                valid = valid && main.allSatisfy { off.color($0.id) == .white }
                if !expected.isEmpty {
                    let rev = effects.revision
                    effects.update(cfg,active:[])
                    effects.delivered(levels,revision:rev,at:1)
                    valid = valid && effects.next(at:1,confirmed:board) == idle
                    effects.delivered(idle,revision:effects.revision,at:1)
                    valid = valid && effects.next(at:100000,confirmed:board) == nil
                    effects.invalidate()
                    valid = valid && effects.next(at:100001,confirmed:board) == idle
                }
                count += 1
            }
        }}
    }}
    equal(count,1152)
    check(valid)
    cfg = Configuration()
    cfg.keyCount = 1
    equal(cfg.names(84),"Del")
    cfg.keyCount = 2
    equal(cfg.names(90),"Home · End")
    cfg.keyCount = 3
    equal(cfg.names(96),"Pause · PgUp · PgDn")
    var effects = Effects()
    for (active,mask) in [([Origin.codex],[0,3,3]),([.codex,.feishu],[0,0,3]),
                          ([.feishu],[3,0,3]),([.feishu,.wechat],[3,0,0]),
                          ([.codex,.feishu,.wechat],[0,0,0]),([.codex,.wechat],[0,3,0]),
                          ([.wechat],[3,3,0]),([],[3,3,3])] {
        effects.update(cfg,active:Set(active))
        let sent = mask.map(UInt8.init)
        equal(effects.next(at:0,confirmed:board),sent)
        effects.delivered(sent,revision:effects.revision,at:0)
        equal(effects.next(at:0.65,confirmed:board),active.isEmpty ? nil : idle)
        equal(effects.target?.light,board.light)
    }
    cfg.idleDark = false
    effects.update(cfg,active:[])
    equal(effects.next(at:100,confirmed:board),[0,0,0])
    equal(effects.target?.light,board.light)
    let root = try tempFolder()
    defer { try? FileManager.default.removeItem(at:root) }
    let store = LocalStore(at:root)
    try store.savePreferences(cfg)
    check(try !store.preferences().darkStandby)
    cfg.idleDark = true
    check(cfg.darkStandby)
}
