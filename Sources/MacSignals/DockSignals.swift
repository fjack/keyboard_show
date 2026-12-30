import AppKit
import ApplicationServices
#if canImport(SignalCore)
import SignalCore
#endif

public enum AXAccess {
    public static func get(_ el:AXUIElement, _ key:String)->(AXError,CFTypeRef?) {
        var value:CFTypeRef?
        let err=AXUIElementCopyAttributeValue(el,key as CFString,&value)
        return (err,value)
    }
    public static func attribute<T>(_ el:AXUIElement,_ key:String)->T? {
        let (code,value)=get(el,key)
        return code == .success ? value as? T : nil
    }
}

public enum DockSignals {
    // On 27.3 and later, request the Dock only. A user may have granted
    // accessibility for an unrelated app, so checking global trust isn't enough.
    public static func permitted(prompt:Bool = false) -> Bool {
        var options:[String:Any] = ["AXTrustedCheckOptionPrompt":prompt]
        #if compiler(>=6.4)
        if #available(macOS 27.3, *) {
            options[kAXTrustedCheckOptionTargetBundleIdentifier as String] = "com.apple.dock"
        }
        #endif
        return AXIsProcessTrustedWithOptions(options as CFDictionary)
    }

    public static func read(_ enabled:Set<Origin> = [.feishu,.wechat]) -> [Origin:Badge] {
        var result=[Origin:Badge]()
        var live=Set<Origin>()
        for o in [Origin.feishu,.wechat] {
            if !enabled.contains(o) {result[o]=Badge(.disabled)}
            else if NSRunningApplication.runningApplications(withBundleIdentifier:o.bundleID).isEmpty { result[o]=Badge(.closed) }
            else {live.insert(o);result[o]=Badge(.unknown(.absent))}
        }
        guard !live.isEmpty else {return result}
        guard permitted() else {for o in live {result[o]=Badge(.unknown(.permission))};return result}
        guard let dock=NSRunningApplication.runningApplications(withBundleIdentifier:"com.apple.dock").first else {
            for o in live {result[o]=Badge(.unknown(.dock))};return result
        }
        let root=AXUIElementCreateApplication(dock.processIdentifier)
        AXUIElementSetMessagingTimeout(root,0.35)
        guard let lists:[AXUIElement]=AXAccess.attribute(root,"AXChildren"),!lists.isEmpty else {
            for o in live {result[o]=Badge(.unknown(.dock))};return result
        }
        for list in lists {
            guard let children:[AXUIElement]=AXAccess.attribute(list,"AXChildren") else {continue}
            for item in children {
                guard let url:URL=AXAccess.attribute(item,"AXURL"),url.pathExtension=="app",
                      ["Lark.app","WeChat.app","微信.app","Feishu.app","飞书.app"].contains(url.lastPathComponent),
                      let origin=live.first(where:{$0.bundleID==Bundle(url:url)?.bundleIdentifier}) else {continue}
                var names:CFArray?
                let status=AXUIElementCopyAttributeNames(item,&names)
                guard status == .success else {result[origin]=Badge(.unknown(.unavailable));continue}
                guard (names as? [String])?.contains("AXStatusLabel")==true else {result[origin]=Badge(.unknown(.missingField));continue}
                let (error,value)=AXAccess.get(item,"AXStatusLabel")
                if error == .success, let label=value as? String { result[origin]=Badge.parse(label) }
                else if error == .noValue { result[origin]=Badge(.clear,number:0) }
                else {result[origin]=Badge(.unknown(.unavailable))}
                live.remove(origin)
                if live.isEmpty {return result}
            }
        }
        return result
    }
}
