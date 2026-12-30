import Foundation
import SignalCore
import MacSignals

func launchChecks() throws {
    let folder = try tempFolder()
    defer { try? FileManager.default.removeItem(at:folder) }
    let store = LocalStore(at:folder)
    var lights = Configuration()
    var prefs = try store.launchPreferences()
    equal(prefs,LaunchPreferences())
    equal(LaunchKey.allCases.map(\.label),["PrtSc","ScrLk","Pause"])
    check(!prefs.enabled && prefs.followsColumns && prefs.hasBindings)
    for key in LaunchKey.allCases {equal(prefs.destination(key,lights:lights),nil)}
    try store.savePreferences(lights)
    let url=folder.appendingPathComponent("settings-v1.json")
    let previous=try Data(contentsOf:url)
    prefs.enabled=true
    for key in LaunchKey.allCases {
        let expected:[LaunchApp]=[.codex,.feishu,.wechat]
        equal(prefs.destination(key,lights:lights),expected[key.rawValue])
    }
    lights.move(.wechat,to:84)
    lights.rules[.wechat]?.enabled=false
    equal(prefs.destination(.printScreen,lights:lights),.wechat)
    equal(prefs.destination(.pause,lights:lights),.codex)
    prefs[.pause] = .none
    prefs[.printScreen] = .vsCode
    equal(prefs.destination(.pause,lights:lights),nil)
    equal(prefs.destination(.printScreen,lights:lights)?.bundleID,"com.microsoft.VSCode")
    lights.move(.wechat,to:96)
    equal(prefs.destination(.printScreen,lights:lights),.vsCode)
    for c in LaunchChoice.allCases {
        for key in LaunchKey.allCases {
            prefs[key]=c
            try store.saveLaunchPreferences(prefs)
            equal(try store.launchPreferences(),prefs)
            if c != .follow && c != .none {
                equal(prefs.destination(key,lights:lights)?.rawValue,c.rawValue)
            }
        }
    }
    check(!prefs.followsColumns && !prefs.hasBindings)
    equal(try Data(contentsOf:url),previous)
    equal(try store.legacySession(),nil)
    prefs.version=2
    rejects(.backup) {try store.saveLaunchPreferences(prefs)}
    let settings=folder.appendingPathComponent("launch-keys.json")
    try Data("{}".utf8).write(to:settings)
    rejects(.backup) {_=try store.launchPreferences()}
    equal(try store.preferences(),Configuration())

    var latch=LaunchLatch()
    func key(_ index:Int,_ down:Bool,_ time:Double,_ source:Int=0,_ ok:Bool=true)->LaunchKey? {
        latch.press(column:index,down:down,source:source,eligible:ok,at:time)
    }
    equal(key(-1,true,0),nil)
    equal(key(3,true,0),nil)
    equal(key(0,true,0,2),nil)
    equal(key(0,true,.nan),nil)
    equal(key(0,true,1),.printScreen)
    equal(key(0,true,1.5,1),nil)
    equal(key(0,true,2),nil)
    equal(key(0,false,2.1),nil)
    equal(key(0,true,2.3,1),nil)
    equal(key(1,true,2.31,1),.scrollLock)
    equal(key(2,true,2.31),.pause)
    equal(key(0,false,2.32,1),nil)
    equal(key(0,true,2.4,0,false),nil)
    equal(key(0,true,2.8),nil)
    equal(key(0,false,3),nil)
    equal(key(0,true,3.01),.printScreen)
    equal(key(0,false,3.02),nil)
    equal(key(0,true,3.05,1),nil)
    equal(key(0,false,3.1,1),nil)
    equal(key(0,true,3.30),.printScreen)
    let other=ShortcutPair(0x700000004,0x700000005)
    let all=Set(LaunchKey.allCases)
    equal(ShortcutPair.desired(for:[.printScreen]),[])
    equal(ShortcutPair.desired(for:[.pause]),[.pause])
    equal(ShortcutPair.desired(for:[.scrollLock]),[.scrollLock])
    let ours=try ShortcutPair.additions(to:[other],for:all)
    equal(ours,[.scrollLock,.pause])
    equal(try ShortcutPair.additions(to:[other,.pause],for:all),[.scrollLock])
    equal(try ShortcutPair.additions(to:ours,for:all),[])
    equal(ShortcutPair.removing(ours,from:[other]+ours+[other]),[other,other])
    equal(ShortcutPair.removing(ours,from:[.pause,other]),[other])
    equal(ShortcutPair.removing([other],from:[other]),[other])
    for p in ours {
        for conflict in [ShortcutPair(p.source,5),ShortcutPair(5,p.source),ShortcutPair(p.destination,5)] {
            do { _=try ShortcutPair.additions(to:[conflict],for:all);check(false) }
            catch {equal(error as? ShortcutMappingIssue,.conflict)}
        }
    }
}
