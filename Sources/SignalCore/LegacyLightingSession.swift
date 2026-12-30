import Foundation

// Compatibility for interrupted 1.2.1 or earlier sessions only. No initializer
// from a live keyboard and no API to start, display or flash using an old record.
private extension BoardImage {
    var legacyValid: Bool {
        guard light.count == 7, light[1] == 2, (1...4).contains(Int(light[2])),
              picture.count == 384 else { return false }
        let modeOK = (light[0] == 19 && light[3] == 4 && light.suffix(3).contains(where:{$0 != 0})) ||
                     (light[0] == 1 && light[3] == 7) ||
                     (light[0] == 13 && Array(light[3...]) == [0,0,200,200])
        return modeOK
    }
}

public struct LegacyLightingSession: Codable, Equatable, Sendable {
    public let version: Int
    public let location: UInt32
    public let started: Date
    public let original: BoardImage
    public private(set) var confirmed: BoardImage
    public private(set) var intent: BoardImage?
    public private(set) var used = 0
    public private(set) var pictures = 0
    public private(set) var modes = 0
    public private(set) var lastChange: Date?
    public private(set) var finishing = false
    public var valid: Bool {
        version == 1 && location != 0 && original == .baseline && confirmed.legacyValid &&
        (intent?.legacyValid ?? true) && [used,pictures,modes].allSatisfy { $0 >= 0 && $0 < Int.max } &&
        (used == 0) == (lastChange == nil)
    }
    private func check(_ board: BoardIO) throws -> BoardImage {
        guard valid else { throw DeviceProblem.backup }
        guard board.location == location else { throw DeviceProblem.port }
        let image = try board.read()
        guard image == confirmed || image == intent || image == original else { throw DeviceProblem.external }
        return image
    }
    public func verify(_ board: BoardIO) throws {
        guard try check(board) == confirmed, intent == nil else { throw DeviceProblem.external }
    }

    // Persist the next exact state BEFORE any command. If interrupted, either the
    // last verified state or that one target is recoverable. Never replay a write.
    private mutating func commit(_ target: BoardImage, on board: BoardIO, persist: (LegacyLightingSession) throws -> Void) throws {
        guard confirmed != target else { return }
        let mode = confirmed.light != target.light
        guard finishing, target.legacyValid, target.light == original.light,
              mode != (confirmed.picture != target.picture) else { throw DeviceProblem.unexpected }
        guard mode || (target == .baseline && confirmed.light == original.light) else {
            throw DeviceProblem.unsupported
        }
        intent = target
        if mode { modes += 1 } else { pictures += 1 }
        guard valid else { throw DeviceProblem.backup }
        try persist(self)
        do {
            if mode { try board.light(from:confirmed,to:target.light,initial:[]) }
            else { try board.restoreFactoryPicture(from:confirmed) }
            guard try board.read() == target else { throw DeviceProblem.unverified }
        } catch let error as DeviceProblem {
            // A transport failure mid-transaction is not a request to retry.
            if error == .partial || error == .external { throw error }
            throw DeviceProblem.unverified
        } catch { throw DeviceProblem.unverified }
        confirmed = target
        intent = nil
        try persist(self)
    }
    public mutating func restore(on board: BoardIO, persist: (LegacyLightingSession) throws -> Void) throws {
        let live = try check(board)
        guard try board.read() == live else { throw DeviceProblem.external }
        finishing = true
        confirmed = live
        intent = nil
        try persist(self)
        // Leave picture mode before putting the original slot back.
        try commit(BoardImage(light:original.light,picture:confirmed.picture),on:board,persist:persist)
        try commit(original,on:board,persist:persist)
        try verify(board)
    }
}
