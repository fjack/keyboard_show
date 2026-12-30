import Foundation

public enum DeviceProblem: String, Error, Equatable, Sendable {
    case offline, ambiguous, busy, secure, permission, usb, unexpected, unsupported
    case external, unverified, partial, backup, pending, baseline, port, inactive
    public var label: String {
        switch self {
        case .offline: return "未连接有线 MK870"
        case .ambiguous: return "检测到多把匹配的键盘"
        case .busy: return "设备正被占用"
        case .secure: return "等待系统结束安全输入"
        case .permission: return "系统拒绝访问键盘"
        case .usb: return "USB 通信失败"
        case .unexpected: return "设备应答异常"
        case .unsupported: return "型号或固件版本不匹配"
        case .external: return "灯效已被其他操作更改，已停止写入"
        case .unverified: return "写入结果未能确认，请自检"
        case .partial: return "灯图传输中断，已停止写入"
        case .backup: return "恢复记录不可用"
        case .pending: return "上次接管未结束，请先核对并恢复"
        case .baseline: return "起始灯光与已验证的冰蓝和原图不符"
        case .port: return "请接回同一 USB 接口"
        case .inactive: return "当前没有接管记录"
        }
    }
    public var temporary: Bool {
        self == .offline || self == .secure || self == .busy
    }
}

public struct BoardImage: Codable, Equatable, Sendable {
    public let light: [UInt8]
    public let picture: [UInt8]
    public init(light: [UInt8], picture: [UInt8]) {
        self.light = light
        self.picture = picture
    }
    public static let baseline = BoardImage(light:Frame.ice, picture:Frame.factoryPicture)
    public var valid: Bool {
        guard light.count == 7, light[1] == 2, (1...4).contains(Int(light[2])),
              picture.count == 384 else { return false }
        let modeOK = (light[0] == 19 && light[3] == 4 && light.suffix(3).contains(where:{$0 != 0})) ||
                     (light[0] == 1 && light[3] == 7) ||
                     (light[0] == 13 && Array(light[3...]) == [0,0,200,200])
        return modeOK
    }
    public func displaying(_ frame: Frame) -> BoardImage {
        BoardImage(light:frame.light, picture:picture)
    }
}

// Only a verified MK870 on the same USB path may participate in a transaction.
// The production adapter holds a non-exclusive HID handle and a per-user writer lock.
public protocol BoardIO: AnyObject {
    var location: UInt32 { get }
    func read() throws -> BoardImage
    func light(from: BoardImage, to: [UInt8], initial:[UInt8]) throws
    func restoreFactoryPicture(from: BoardImage) throws
    func columns(from: BoardImage, dark: [UInt8]) throws
}

public struct LightingSession: Codable, Equatable, Sendable {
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
        version == 1 && location != 0 && original == .baseline && confirmed.valid &&
        (intent?.valid ?? true) && [used,pictures,modes].allSatisfy { $0 >= 0 && $0 < Int.max } &&
        (used == 0) == (lastChange == nil)
    }
    public init(beginningOn board: BoardIO, now: Date) throws {
        guard board.location != 0 else { throw DeviceProblem.port }
        let first = try board.read()
        guard first == .baseline, try board.read() == first else { throw DeviceProblem.baseline }
        version = 1
        location = board.location
        started = now
        original = first
        confirmed = first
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
    private mutating func commit(_ target: BoardImage, on board: BoardIO, initial:[UInt8] = [], persist: (LightingSession) throws -> Void) throws {
        guard confirmed != target else { return }
        let mode = confirmed.light != target.light
        guard target.valid, mode != (confirmed.picture != target.picture) else { throw DeviceProblem.unexpected }
        if mode {
            guard finishing ? target.light == original.light :
                    (target.light.first == 19 && ColumnLevels.valid(initial)) else { throw DeviceProblem.unsupported }
        } else {
            // Only recovery of a pre-1.2 journal may put the exact original
            // 384 bytes back. No presentation can request a picture.
            guard finishing, target == .baseline, confirmed.light == original.light else {
                throw DeviceProblem.unsupported
            }
        }
        intent = target
        if mode { modes += 1 } else { pictures += 1 }
        guard valid else { throw DeviceProblem.backup }
        try persist(self)
        do {
            if mode { try board.light(from:confirmed,to:target.light,initial:initial) }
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
    @discardableResult
    public mutating func display(_ frame: Frame, on board: BoardIO, now: Date,
                                 persist: (LightingSession) throws -> Void) throws -> Bool {
        guard !finishing, intent == nil else { throw DeviceProblem.pending }
        guard confirmed.picture == original.picture, pictures == 0,
              confirmed.light.first != 13, frame.light.first == 19,
              ColumnLevels.valid(frame.idleLevels) else {throw DeviceProblem.pending}
        try verify(board)
        let target = confirmed.displaying(frame)
        guard target.valid else { throw DeviceProblem.unexpected }
        guard target != confirmed else { return false }
        used += 1
        lastChange = now
        try commit(target,on:board,initial:frame.idleLevels,persist:persist)
        return true
    }

    // Temporary level changes never touch the journal or the picture slot.
    public func pulse(on board: BoardIO, dark:[UInt8]) throws {
        guard valid, !finishing, intent == nil, pictures == 0, confirmed.picture == original.picture, confirmed.light.first == 19 else { throw DeviceProblem.pending }
        guard board.location == location else { throw DeviceProblem.port }
        guard ColumnLevels.valid(dark) else { throw DeviceProblem.unsupported }
        try board.columns(from:confirmed,dark:dark)
    }

    public mutating func restore(on board: BoardIO, persist: (LightingSession) throws -> Void) throws {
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
