import Foundation
import KeyboardHID
import SignalCore
import MacSignals

private func activeSet(_ bits:Int)->Set<Origin> {
    Set(Origin.allCases.enumerated().compactMap{bits & (1 << $0.offset) == 0 ? nil : $0.element})
}

func arrowChecks() throws {
    let all=KeyPosition.all.map(\.id)
    equal(ArrowLight.allCases.map(\.name),["↑","←","↓","→"])
    check(ArrowLight.positions.isDisjoint(with:KeyPosition.reminders))
    let folder=try tempFolder()
    defer {try? FileManager.default.removeItem(at:folder)}
    let store=LocalStore(at:folder)
    var cfg=Configuration()
    cfg.idleDark=false
    cfg.setArrows(on:false)
    check(cfg.idleDark && cfg.arrowMask==0)
    equal(cfg.idleLevels,[6,6,6])
    cfg.setArrow(.up,on:true)
    check(cfg.arrowOn(.down) && cfg.arrowOn(.up))
    cfg.setArrow(.up,on:false)
    check(cfg.arrowOn(.down) && !cfg.arrowOn(.up))
    equal(cfg.idleLevels,[6,5,6])
    cfg.setArrow(.down,on:false)
    check(!cfg.arrowOn(.up) && !cfg.arrowOn(.down))
    cfg.idleDark=false
    equal(cfg.arrowMask,15)
    equal(cfg.idleLevels,[0,0,0])
    cfg.setArrow(.right,on:false)
    check(cfg.idleDark && !cfg.arrowOn(.right))
    cfg.arrowMask=16
    rejects(.backup) {try store.savePreferences(cfg)}
    var validMasks=0,layouts=0
    for mask:UInt8 in 0...15 {
        cfg.arrowMask=mask
        if mask & 1 != 0 && mask & 4 == 0 {
            check(!cfg.valid)
            rejects(.backup) {try store.savePreferences(cfg)}
            continue
        }
        validMasks+=1
        check(cfg.valid)
        try store.savePreferences(cfg)
        equal(try store.preferences(),cfg)
        let resting=ArrowLight.dark(mask)
        equal(resting.count,4-mask.nonzeroBitCount)
        for arrow in ArrowLight.allCases {
            for on in [true,false] {
                var variant=cfg
                variant.setArrow(arrow,on:on)
                check(variant.valid)
                equal(variant.arrowOn(arrow),on)
            }
        }
        for count in 1...3 {
            cfg.keyCount=count
            for a in KeyPosition.supported {for b in KeyPosition.supported where a != b {
                cfg.move(.codex,to:a)
                cfg.move(.feishu,to:b)
                for bits in 0...7 {
                    let active=activeSet(bits),frame=Frame(cfg,active:active)
                    let live=BoardImage.baseline.displaying(frame)
                    equal(live.picture,Frame.factoryPicture)
                    let anchors=Set(active.map{cfg.rules[$0]!.position})
                    var dark=resting.union(KeyPosition.reminders)
                    if anchors.contains(84) { dark.remove(53) }
                    if anchors.contains(90) { dark.subtract([82,59]) }
                    if anchors.contains(96) { dark.remove(65) }
                    for anchor in anchors {dark.subtract((anchor+3-count)..<(anchor+3))}
                    var e=Effects()
                    e.update(cfg,active:active)
                    for step in 0...1 {
                        let expected=step == 0 ? dark : resting.union(KeyPosition.reminders)
                        let levels = step == 0 ? frame.pulseLevels : frame.idleLevels
                        let preview=LightPreview(draft:frame,step:step)
                        let actual=LightPreview(confirmed:live,active:frame,levels:levels)
                        equal(actual,preview)
                        equal(preview.dark,expected)
                        check(all.allSatisfy{preview.color($0)==(expected.contains($0) ? RGB(0):.white)})
                        equal(e.next(at:Double(step),confirmed:live),step == 1 && active.isEmpty ? nil:levels)
                        e.delivered(levels,revision:e.revision,at:Double(step))
                    }
                    layouts+=1
                }
            }}
        }
    }
    equal(validMasks,12)
    equal(layouts,1728)
    var packet=[UInt8](repeating:0,count:64)
    var allowed=0
    for x:UInt8 in 0...7 {for y:UInt8 in 0...7 {for z:UInt8 in 0...7 {
        let levels=[x,y,z]
        let expected=[0,1,2,3,6].contains(x) && [0,1,2,3,5,6].contains(y) && [0,1,2,3,6].contains(z)
        equal(ColumnLevels.valid(levels),expected)
        equal(ks_encode_columns(levels,3,&packet,64)==KS_OK,expected)
        if expected {
            allowed+=1
            equal(Array(packet[23...25]),[6-x,6-y,6-z])
            equal(packet[0],13)
        }
    }}}
    equal(allowed,150)
}

func arrowSessionChecks() throws {
    let folder=try tempFolder()
    defer {try? FileManager.default.removeItem(at:folder)}
    let store=LocalStore(at:folder)
    for idle in ["bright","dark","arrowsOff","onlyDown"] {
        var cfg=Configuration()
        cfg.idleDark=idle != "bright"
        if idle=="arrowsOff" || idle=="onlyDown" {cfg.setArrows(on:false)}
        if idle=="onlyDown" {cfg.setArrow(.down,on:true)}
        let board=FakeBoard()
        var e=Effects()
        let session=DeviceSession(store:store,connect:{board})
        check(session.run(.start).verified)
        var t=0.0
        for mask in [0,1,3,7,7,6,4,0] {
            e.update(cfg,active:activeSet(mask))
            let event=session.run(.apply,frame:e.target)
            check(event.verified && event.problem == nil)
            equal(event.changed,t==0)
            for _ in 0..<7 {
                if let levels=e.next(at:t,confirmed:board.actual) {
                    try session.pulse(levels)
                    e.delivered(levels,revision:e.revision,at:t)
                }
                t+=1
            }
            equal(board.actual.picture,Frame.factoryPicture)
            equal(board.writes,["mode"])
            equal(event.session?.pictures,0)
            equal(event.session?.modes,1)
            equal(try store.legacySession(),nil)
        }
        equal(board.levels.count,44)
        equal(board.levels.last,cfg.idleLevels)
        equal(board.initialIdle.first,cfg.idleLevels)
        let result = session.run(.stop,frame:e.target)
        equal(board.writes,["mode"])
        equal(result.receipt?.pictures,0)
        equal(result.receipt?.modes,1)
        equal(board.actual.light,e.target?.light)
        print("  Simulated \(idle)     pictures=0 modes=1+0 temporary=\(board.levels.count) initial=1")
    }
}

func migrationChecks() throws {
    let folder=try tempFolder()
    defer {try? FileManager.default.removeItem(at:folder)}
    let store=LocalStore(at:folder)
    let file=folder.appendingPathComponent("settings-v1.json")
    let old="""
    {"version":1,"tempo":"normal","brightness":4,"effect":"attention","base":{"red":255,"green":255,"blue":255},"rules":["codex",{"enabled":true,"position":84,"color":{"blue":0,"red":255,"green":0}},"feishu",{"enabled":true,"position":90,"color":{"blue":245,"green":24,"red":0}},"wechat",{"enabled":true,"position":96,"color":{"red":0,"blue":0,"green":239}}],"keyCount":3,"idleDark":false}
    """
    for effect in ["steady","attention","blink"] {
        for idle in [true,false] {
            var value=try JSONSerialization.jsonObject(with:Data(old.utf8)) as! [String:Any]
            value["effect"]=effect
            value["idleDark"]=idle
            try JSONSerialization.data(withJSONObject:value).write(to:file)
            let cfg=try store.preferences(migrate:true)
            equal(cfg.effect,.blink)
            equal(cfg.version,2)
            equal(cfg.arrowMask,15)
            equal(cfg.base,.white)
            equal(cfg.idleDark,idle)
            let stored=String(decoding:try Data(contentsOf:file),as:UTF8.self)
            for obsolete in ["attention","steady","color"] {check(!stored.contains(obsolete))}
            equal(try store.preferences(migrate:true),cfg)
            var engine=Effects()
            for mask in [0,1,3,7,6,0] {
                engine.update(cfg,active:activeSet(mask))
                equal(engine.target?.light.first,19)
                equal(BoardImage.baseline.displaying(engine.target!).picture,Frame.factoryPicture)
            }
        }
    }
    var value=try JSONSerialization.jsonObject(with:Data(old.utf8)) as! [String:Any]
    value.removeValue(forKey:"idleDark")
    value["effect"]="steady"
    value["base"]=["red":0,"green":0,"blue":0]
    try JSONSerialization.data(withJSONObject:value).write(to:file)
    let formerlyBlack=try store.preferences(migrate:true)
    equal(formerlyBlack.base,.white)
    check(!formerlyBlack.darkStandby)
    value["effect"]="unknown"
    try JSONSerialization.data(withJSONObject:value).write(to:file)
    rejects(.backup) { _=try store.preferences(migrate:true) }
    // A valid legacy journal authorizes only restoration of a confirmed
    // physical state. Neither the old picture nor its intent can be replayed.
    let board=FakeBoard()
    let now=Date()
    let journal=folder.appendingPathComponent("mk870-1056-v201.json")
    let baseline=try JSONSerialization.jsonObject(with:JSONEncoder().encode(BoardImage.baseline))
    let oldImage=BoardImage(light:[13,2,4,0,0,200,200],picture:[UInt8](repeating:42,count:384))
    let image=try JSONSerialization.jsonObject(with:JSONEncoder().encode(oldImage))
    let pending=BoardImage(light:Frame.ice,picture:oldImage.picture)
    for scenario in 0...4 {
        var data:[String:Any]=["version":1,"location":42,"started":now.timeIntervalSinceReferenceDate,
              "original":baseline,"confirmed":baseline,"modes":1,"finishing":false]
        data["pictures"]=1
        data["used"]=1
        data["lastChange"]=now.timeIntervalSinceReferenceDate
        if scenario==1 || scenario==2 {
            data["intent"]=try JSONSerialization.jsonObject(with:JSONEncoder().encode(pending))
            board.actual=scenario==1 ? pending : .baseline
        } else {
            data["confirmed"]=image
            board.actual=oldImage
        }
        try JSONSerialization.data(withJSONObject:data).write(to:journal)
        board.writes=[]
        let current=DeviceSession(store:store,connect:{board})
        equal(current.run(.start).problem,.pending)
        rejects(.inactive) { try current.pulse([3,3,3]) }
        check(current.run(.stop).verified)
        equal(try store.legacySession()?.pictures,1)
        rejects(.pending) {try store.canStart()}
        check(board.writes.isEmpty)
        if scenario==3 {
            board.actual=BoardImage(light:oldImage.light,picture:Frame.factoryPicture)
            rejects(.external) {_=try store.restore(on:board,now:now)}
            check(board.writes.isEmpty)
            board.actual=oldImage
        }
        if scenario==4 {
            board.failAfter = .unverified
            rejects(.unverified) {_=try store.restore(on:board,now:now)}
            equal(board.writes,["mode"])
            board.failAfter=nil
        }
        _=try store.restore(on:board,now:now)
        equal(board.actual,.baseline)
        equal(board.writes,scenario==2 ? [] : (scenario==1 ? ["picture"] : ["mode","picture"]))
        equal(try store.legacySession(),nil)
    }
}
