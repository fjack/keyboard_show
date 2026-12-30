import Foundation
import MacSignals
import SignalCore

func configChecks() throws {
    let root = try tempFolder()
    defer { try? FileManager.default.removeItem(at:root) }
    let store = LocalStore(at:root)
    var config = try store.preferences()
    equal(config,Configuration())
    check(config.valid)
    config.move(.wechat,to:84)
    equal(config.rules[.codex]?.position,96)
    equal(config.rules[.wechat]?.position,84)
    config.move(.feishu,to:6)
    equal(config.rules[.feishu]?.position,90)
    config.rules[.feishu]?.enabled = false
    config.base = RGB(0x305560)
    config.brightness = 2
    equal(Frame(config,active:[.feishu]).lit,[])
    equal(Frame(config,active:[.feishu],simulated:true).lit.count,3)
    equal(LightPreview(draft:Frame(config,active:[.codex,.feishu])).color(96).hex,"#305560")
    equal(Frame(config,active:[]).light,[19,2,2,4,48,85,96])
    equal(config.effect,.blink)
    equal(config.keyCount,3)
    config.tempo = .slow
    config.keyCount = 2
    config.move(.feishu,to:98)
    equal(config.rules[.feishu]?.position,96)
    config.move(.feishu,to:91)
    equal(config.rules[.feishu]?.position,90)
    try store.savePreferences(config)
    equal(try store.preferences(),config)
    var old = try JSONSerialization.jsonObject(with:JSONEncoder().encode(config)) as! [String:Any]
    for k in ["tempo","effect","keyCount","idleDark"] { old.removeValue(forKey:k) }
    old["quiet"] = true
    let migrated = try JSONDecoder().decode(Configuration.self,from:JSONSerialization.data(withJSONObject:old))
    equal(migrated.rules,config.rules)
    equal(migrated.base,config.base)
    equal(migrated.effect,.blink)
    equal(migrated.keyCount,3)
    check(migrated.darkStandby)
    check(try !store.reconnect())
    try store.rememberConnection(true)
    check(try store.reconnect())
    try store.rememberConnection(false)
    check(try !store.reconnect())
    for count in [-1,0,4] {
        config.keyCount = count
        check(!config.valid)
        rejects(.backup) { try store.savePreferences(config) }
    }
    config.keyCount = 3
    config.rules[.codex]?.position = 84
    check(!config.valid)
    let data = try Data(contentsOf:root.appendingPathComponent("settings-v1.json"))
    let serialized = String(decoding:data,as:UTF8.self)
    for key in ["chat_text","thread_id","history","item_json","password","active","lastSuccess"] {
        check(!serialized.contains(key))
    }
}
func signalChecks() {
    for b in [""," ","0","0 条未读消息","0 unread","０"] { equal(Badge.parse(b).state,.clear) }
    for b in ["1"," 23 ","1,003","99+","１２３","10条未读","3 unread messages","1 notification"] {
        equal(Badge.parse(b).state,.active)
    }
    for b in ["-1","!", "•", "●", "0+", "new", "3 errors","A1","1.5"] {
        equal(Badge.parse(b).state,.unknown(.unrecognized))
    }
    var signals = SignalState()
    let start = Date()
    let all = Set(Origin.allCases)
    signals.update([.codex:.clear,.feishu:.active,.wechat:.active],enabled:all,at:start)
    equal(signals.active,[.feishu,.wechat])
    signals.update([.codex:.active,.feishu:.unknown(.permission),.wechat:.clear],enabled:all,at:start+14)
    equal(signals.active,[.codex,.feishu])
    signals.update([.codex:.active,.feishu:.unknown(.permission),.wechat:.closed],enabled:all,at:start+15)
    equal(signals.active,[.codex])
    equal(signals.sources[.wechat]?.reading,.closed)
    signals.update([.codex:.active],enabled:[],at:start+16)
    equal(signals.active,[])
    equal(signals.sources[.codex]?.reading,.disabled)
    signals.update([.codex:.active,.feishu:.active,.wechat:.active],enabled:all,at:start+17)
    signals.update([.codex:.syncing,.feishu:.active,.wechat:.active],enabled:all,at:start+20)
    equal(signals.active,[.feishu,.wechat])
    equal(signals.running,all)
    equal(signals.sources[.codex]?.reading.label(.codex),"等待同步")
    signals.update([.codex:.active,.feishu:.active,.wechat:.active],enabled:all,at:start+23)
    equal(signals.active,all)
    let a = Frame(Configuration(),active:[.codex])
    let b = Frame(Configuration(),active:[.wechat])
    var q = FrameQueue()
    q.update(a,at:0)
    equal(q.begin(at:0.999,allowed:true),nil)
    equal(q.begin(at:1,allowed:false),nil)
    equal(q.begin(at:2,allowed:true),a)
    q.update(b,at:3)
    equal(q.begin(at:4,allowed:true),nil)
    q.finish(success:true)
    equal(q.begin(at:5,allowed:true),b)
    equal(q.begin(at:5.01,allowed:true),nil)
    q.deferWrite()
    q.update(a,at:21)
    for i in 0..<100 {
        q.update(a,at:Double(22+i))
        equal(q.begin(at:Double(22+i),allowed:true),nil)
    }
    q.update(b,at:200)
    equal(q.begin(at:201,allowed:true),b)
    q.finish(success:false)
    check(q.stopped)
    equal(q.begin(at:300,allowed:true),nil)
    q.reset(current:a)
    check(!q.stopped)
    q.update(b,at:302)
    q.update(a,at:302.2)
    equal(q.begin(at:304,allowed:true),nil)
}

func closureChecks() {
    let all = Set(Origin.allCases)
    let start = Date()
    var state = SignalState()
    let normal: [Origin:Reading] = [.codex:.clear,.feishu:.clear,.wechat:.active]
    let missing: [Origin:Reading] = [.codex:.closed,.feishu:.closed,.wechat:.closed]
    let single: [Origin:Reading] = [.codex:.clear,.feishu:.clear,.wechat:.closed]
    var retries = 0
    func poll(_ values:[Origin:Reading], _ second:[Origin:Reading], _ seconds:Int) {
        let fresh = Sample.confirmClosures(values,previouslyRunning:state.running) {
            retries += 1
            return second
        }
        state.update(fresh,enabled:all,at:start+Double(seconds))
    }
    poll(normal,missing,0)
    equal(state.running,all)
    equal(state.active,[.wechat])
    equal(retries,0)
    poll(missing,normal,3)
    equal(retries,1)
    equal(state.active,[.wechat])
    equal(state.running,all)
    poll(missing,missing,6)
    equal(state.running,[])
    equal(state.active,[.wechat])
    equal(state.sources[.wechat]?.reading,.unknown(.unavailable))
    equal(retries,2)
    poll(normal,missing,9)
    equal(state.active,[.wechat])
    equal(retries,2)
    poll([.codex:.clear,.feishu:.clear,.wechat:.clear],missing,12)
    equal(state.active,[])
    equal(retries,2)
    poll(normal,missing,15)
    poll(single,normal,18)
    equal(retries,2)
    equal(state.active,[])
    equal(state.sources[.wechat]?.reading,.closed)
    poll(normal,missing,21)
    poll(missing,missing,24)
    equal(state.active,[.wechat])
    poll(missing,normal,27)
    equal(state.active,[])
    equal(state.sources[.wechat]?.reading,.closed)
    equal(retries,3)
    poll(normal,missing,30)
    poll(missing,[.codex:.closed,.feishu:.closed,.wechat:.clear],33)
    equal(state.active,[])
    equal(state.sources[.wechat]?.reading,.clear)
    equal(state.sources[.codex]?.reading,.unknown(.unavailable))
    equal(retries,4)
}
