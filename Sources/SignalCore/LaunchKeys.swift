import Foundation

/// The shortcut assignments deliberately live outside the lighting configuration.
/// There is no general key binding table or command execution in this feature.
public enum LaunchKey:Int, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case printScreen = 0, scrollLock, pause
    public var id: Int { rawValue }
    public var position: Int { KeyPosition.supported[rawValue] }
    public var label: String { KeyPosition.label(position) }
    public var column: String { ["左列","中列","右列"][rawValue] }
    public func owner(in lights:Configuration) -> Origin? {
        Origin.allCases.first { lights.rules[$0]?.position == position }
    }
}

public enum LaunchApp:String, CaseIterable, Sendable, Equatable {
    case codex, feishu, wechat, vsCode
    public init(_ origin: Origin) {
        switch origin { case .codex:self = .codex; case .feishu:self = .feishu; case .wechat:self = .wechat }
    }
    public var name: String {
        switch self {case .codex: return "Codex"; case .feishu: return "飞书"; case .wechat:return "微信"; case .vsCode:return "VS Code"}
    }
    public var bundleID: String {
        switch self {
        case .codex:return Origin.codex.bundleID
        case .feishu:return Origin.feishu.bundleID
        case .wechat:return Origin.wechat.bundleID
        case .vsCode:return "com.microsoft.VSCode"
        }
    }
}
public enum LaunchChoice:String, CaseIterable, Codable, Equatable, Sendable, Identifiable {
    case follow, codex, feishu, wechat, vsCode, none
    public var id: String { rawValue }
    public func application(for key:LaunchKey, lights:Configuration) -> LaunchApp? {
        switch self {
        case .follow: return key.owner(in:lights).map(LaunchApp.init)
        case .none: return nil
        case .codex: return .codex
        case .feishu: return .feishu
        case .wechat: return .wechat
        case .vsCode: return .vsCode
        }
    }
}

public struct LaunchPreferences: Codable, Equatable, Sendable {
    public var version = 1
    public var enabled = false
    public var printScreen:LaunchChoice = .follow
    public var scrollLock:LaunchChoice = .follow
    public var pause:LaunchChoice = .follow
    public init() {}
    public var valid:Bool { version == 1 }
    public var followsColumns: Bool { LaunchKey.allCases.allSatisfy { self[$0] == .follow } }
    public var hasBindings: Bool { LaunchKey.allCases.contains { self[$0] != .none } }
    public subscript(_ key: LaunchKey) -> LaunchChoice {
        get {
            switch key {case .printScreen: return printScreen; case .scrollLock: return scrollLock; case .pause: return pause}
        }
        set {
            switch key {case .printScreen:printScreen = newValue; case .scrollLock:scrollLock = newValue; case .pause:pause = newValue}
        }
    }
    public func destination(_ key: LaunchKey, lights: Configuration) -> LaunchApp? {
        guard valid, enabled else {return nil}
        return self[key].application(for:key,lights:lights)
    }
}

/// A physical press may be represented on both USB keyboard interfaces. Wait
/// for key-up before accepting another press and ignore a delayed duplicate.
public struct LaunchLatch:Sendable {
    private var held = [UInt8](repeating:0,count:3)
    private var last = [TimeInterval](repeating:-100,count:3)
    public init() {}
    public mutating func press(column:Int, down:Bool, source:Int, eligible:Bool, at time:TimeInterval) -> LaunchKey? {
        guard let key=LaunchKey(rawValue:column), (0...1).contains(source), time.isFinite else {return nil}
        let bit:UInt8 = 1 << source
        if !down {
            held[column] &= ~bit
            return nil
        }
        let prior = held[column]
        held[column] |= bit
        guard prior == 0, eligible, time-last[column] >= 0.25 else {return nil}
        last[column] = time
        return key
    }
}
