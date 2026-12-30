import Foundation

public enum Origin: String, CaseIterable, Codable, Identifiable, Sendable {
    case codex, feishu, wechat
    public var id: String { rawValue }
    public var name: String {
        switch self {case .codex: return "Codex"; case .feishu: return "飞书"; case .wechat: return "微信"}
    }
    public var bundleID: String {
        switch self {
        case .codex: return "com.openai.codex"
        case .feishu: return "com.electron.lark"
        case .wechat: return "com.tencent.xinWeChat"
        }
    }
}

public enum Issue: String, Codable, Sendable {
    case permission, dock, absent, missingField, unrecognized, stale, unavailable, unsupported, hidden, incompatible
    public var title: String {
        switch self {
        case .permission: return "需程序坞访问权限"
        case .dock: return "程序坞暂不可用"
        case .absent: return "未找到应用图标"
        case .missingField: return "未找到角标字段"
        case .unrecognized: return "角标格式待确认"
        case .stale: return "状态已过期"
        case .unavailable: return "暂时无法读取"
        case .unsupported: return "未接入"
        case .hidden: return "当前界面不可见"
        case .incompatible: return "版本不匹配"
        }
    }
}
public enum Reading: Equatable, Sendable {
    case clear, active, syncing, unknown(Issue), closed, disabled
    public func label(_ origin:Origin)->String {
        switch self {
        case .clear: return origin == .codex ? "无待处理" : "无角标"
        case .active: return origin == .codex ? "等待处理" : "有未读"
        case .syncing: return "等待同步"
        case .unknown(let reason): return reason.title
        case .closed: return "未运行"
        case .disabled: return "未启用"
        }
    }
    public var code: String {
        switch self {
        case .clear: return "clear"
        case .active: return "active"
        case .syncing: return "syncing"
        case .unknown(let reason):return "unknown.\(reason.rawValue)"
        case .closed:return "closed"
        case .disabled:return "disabled"
        }
    }
}

public struct Badge: Equatable, Sendable {
    public let state: Reading
    // Used transiently by the acceptance probe to detect increases and partial reads.
    public let value: Int?
    public init(_ state: Reading, number:Int?=nil) { self.state=state; self.value=number }
    public static func parse(_ raw:String) -> Badge {
        let s=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        if s.isEmpty { return Badge(.clear,number:0) }
        let allowed=["","条","条未读","条未读消息","个未读","个未读消息","unread","unreadmessages","newmessages","notification","notifications","items","item"]
        let short=s.lowercased().filter{!$0.isWhitespace && $0 != ","}
        guard short.count<=48 else { return Badge(.unknown(.unrecognized)) }
        let digits=short.prefix(while:{$0.isNumber})
        let number=digits.compactMap(\.wholeNumberValue).map(String.init).joined()
        var suffix=String(short.dropFirst(digits.count))
        let plus=suffix.hasPrefix("+")
        if plus { suffix.removeFirst() }
        guard !digits.isEmpty, digits.count == number.count, let n=Int(number), allowed.contains(suffix), !(plus && n==0) else {
            return Badge(.unknown(.unrecognized))
        }
        return Badge(n>0 ? .active : .clear,number:n)
    }
}
