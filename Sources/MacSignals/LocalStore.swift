import Foundation
import Darwin
import SignalCore

public struct LocalStore: Sendable {
    public let root: URL
    public init(at url: URL? = nil) {
        root = url ?? FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
            .appendingPathComponent("Keyboard Show",isDirectory:true)
    }
    private func prepare() throws {
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true,
                                                attributes:[.posixPermissions:0o700])
    }
    private func file(_ name:String) -> URL { root.appendingPathComponent(name) }
    private func load<T: Decodable>(_ type: T.Type, from name: String) throws -> T? {
        let url = file(name)
        guard FileManager.default.fileExists(atPath:url.path) else { return nil }
        do {
            let meta = try url.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey])
            guard meta.isRegularFile == true, meta.isSymbolicLink != true, (meta.fileSize ?? Int.max) < 65536
            else { throw DeviceProblem.backup }
            return try JSONDecoder().decode(type,from:Data(contentsOf:url))
        } catch { throw DeviceProblem.backup }
    }
    private func save<T: Codable & Equatable>(_ data:T, to name:String) throws {
        do {
            try prepare()
            let url = file(name)
            let bytes = try JSONEncoder().encode(data)
            try bytes.write(to:url,options:.atomic)
            try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:url.path)
            let handle = try FileHandle(forWritingTo:url)
            defer { try? handle.close() }
            try handle.synchronize()
            guard try load(T.self,from:name) == data else { throw DeviceProblem.backup }
        } catch { throw DeviceProblem.backup }
    }
    public func preferences(migrate:Bool = false) throws -> Configuration {
        guard let cfg = try load(Configuration.self,from:"settings-v1.json") else { return Configuration() }
        guard cfg.valid else { throw DeviceProblem.backup }
        if migrate {
            struct OldSettings:Decodable {let version:Int; let effect:String?}
            let old = try load(OldSettings.self,from:"settings-v1.json")
            if old?.version != cfg.version || old?.effect != cfg.effect.rawValue {try savePreferences(cfg)}
        }
        return cfg
    }
    public func savePreferences(_ cfg:Configuration) throws {
        guard cfg.valid else { throw DeviceProblem.backup }
        try save(cfg,to:"settings-v1.json")
    }
    public func launchPreferences() throws -> LaunchPreferences {
        let value = try load(LaunchPreferences.self,from:"launch-keys.json") ?? LaunchPreferences()
        guard value.valid else { throw DeviceProblem.backup }
        return value
    }
    public func saveLaunchPreferences(_ value:LaunchPreferences) throws {
        guard value.valid else { throw DeviceProblem.backup }
        try save(value,to:"launch-keys.json")
    }
    private let shortcutJournal="launch-restore.json"
    func shortcutReceipt() throws -> ShortcutReceipt? {
        guard let value=try load(ShortcutReceipt.self,from:shortcutJournal) else {return nil}
        guard value.valid else {throw ShortcutMappingIssue.recovery}
        return value
    }
    func recordShortcutReceipt(_ value:ShortcutReceipt) throws {
        guard value.valid else {throw ShortcutMappingIssue.recovery}
        try save(value,to:shortcutJournal)
    }
    func removeShortcutReceipt() throws {
        try FileManager.default.removeItem(at:file(shortcutJournal))
    }
    private let journal = "mk870-1056-v201.json"
    public func legacySession() throws -> LegacyLightingSession? {
        guard let session = try load(LegacyLightingSession.self,from:journal) else { return nil }
        guard session.valid else { throw DeviceProblem.backup }
        return session
    }
    private func record(_ session: LegacyLightingSession) throws {
        guard session.valid else { throw DeviceProblem.backup }
        try save(session,to:journal)
    }
    public func previous() throws -> Receipt? { try load(Receipt.self,from:"latest.json") }
    public func canStart() throws {
        guard try legacySession() == nil else { throw DeviceProblem.pending }
    }
    public func rememberConnection(_ on:Bool) throws { try save(on,to:"connection.json") }
    public func reconnect() throws -> Bool { try load(Bool.self,from:"connection.json") ?? false }
    // A kernel lock replaces the former persistent "active" journal. The
    // zero-length file contains no lighting data. The OS releases it on exit.
    func claimLighting() throws -> LightingLease {
        try prepare()
        return try LightingLease(file("lighting.lock").path)
    }
    public func restore(on board:BoardIO,now:Date) throws -> Receipt {
        let claim = try claimLighting()
        defer { withExtendedLifetime(claim) {} }
        guard var session = try legacySession() else { throw DeviceProblem.inactive }
        try session.restore(on:board,persist:record)
        let receipt = Receipt(start:session.started, finish:now, used:session.used,
                              pictures:session.pictures, modes:session.modes)
        try save(receipt,to:"latest.json")
        try FileManager.default.removeItem(at:file(journal))
        return receipt
    }
}

public struct Receipt: Codable, Equatable, Sendable {
    public let start,finish: Date
    public let used,pictures,modes: Int
}

final class LightingLease {
    private let fd:Int32
    init(_ path:String) throws {
        let file = open(path,O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW,0o600)
        guard file >= 0 else { throw DeviceProblem.backup }
        var meta = stat()
        guard fstat(file,&meta) == 0, meta.st_uid == getuid(), meta.st_mode & S_IFMT == S_IFREG else {
            close(file)
            throw DeviceProblem.backup
        }
        guard flock(file,LOCK_EX | LOCK_NB) == 0 else {
            close(file)
            throw DeviceProblem.busy
        }
        fd = file
    }
    deinit { close(fd) }
}
