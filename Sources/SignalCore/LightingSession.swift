import Foundation

public enum DeviceProblem: String, Error, Equatable, Sendable {
    case offline, ambiguous, busy, secure, permission, usb, unexpected, unsupported
    case external, unverified, partial, backup, pending, baseline, port, inactive
    public var label: String {
        switch self {
        case .offline: return "未连接有线 MK870"
        case .ambiguous: return "检测到多把匹配的键盘"
        case .busy: return "设备正被占用"
        case .secure: return "安全输入期间，系统暂不允许访问键盘灯光"
        case .permission: return "系统拒绝访问键盘"
        case .usb: return "USB 通信失败"
        case .unexpected: return "设备应答异常"
        case .unsupported: return "型号或固件版本不匹配"
        case .external: return "检测到手动改灯，已保留当前灯效"
        case .unverified: return "写入结果未能确认，请自检"
        case .partial: return "灯图传输中断，已停止写入"
        case .backup: return "恢复记录不可用"
        case .pending: return "检测到旧版未完成的接管记录，请先核对"
        case .baseline: return "两次读回不一致，请等灯效切换完成后重试"
        case .port: return "请接回同一 USB 接口"
        case .inactive: return "键盘联动未开启"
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
    // 0x87 reports the active preset. Its direction nibble also selects the
    // 0x8c picture bank. Directions outside the three user banks have no image.
    public var valid: Bool {
        guard light.count == 7, light[0] <= 19, light[1] <= 6, light[2] <= 6, light[3] >> 4 <= 4 else { return false }
        return picture.count == (light[3] >> 4 < 3 ? 384 : 0)
    }
    public var isReminder: Bool {
        valid && light[0] == 19 && light[1] == 2 && (1...4).contains(light[2]) &&
            light[3] == 4 && light.suffix(3).contains(where:{$0 != 0})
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

/// Live state exists only while linked. No restore target, saved session,
/// or picture transfer is needed. Only the current verified image is retained.
public struct LightingSession: Equatable, Sendable {
    public let location: UInt32
    public let started: Date
    public private(set) var confirmed: BoardImage
    public private(set) var modes = 0
    public var pictures: Int { 0 }
    public var used: Int { modes }

    public init(beginningOn board: BoardIO, now: Date) throws {
        let port = board.location
        guard port != 0 else { throw DeviceProblem.port }
        let first = try board.read()
        guard first.valid else { throw DeviceProblem.unexpected }
        guard try board.read() == first else { throw DeviceProblem.baseline }
        guard board.location == port else { throw DeviceProblem.port }
        location = port
        started = now
        confirmed = first
    }

    public func verify(_ board: BoardIO) throws {
        guard board.location == location else { throw DeviceProblem.port }
        guard try board.read() == confirmed else { throw DeviceProblem.external }
    }

    @discardableResult
    public mutating func display(_ frame: Frame, on board: BoardIO) throws -> Bool {
        guard frame.light.first == 19, ColumnLevels.valid(frame.idleLevels),
              (1...4).contains(frame.brightness), frame.base != RGB(0) else { throw DeviceProblem.unsupported }
        try verify(board)
        guard frame.light != confirmed.light else { return false }
        let sameBank = confirmed.light[3] >> 4 == 0
        modes += 1
        try board.light(from:confirmed,to:frame.light,initial:frame.idleLevels)
        // A preset such as circular wave (15, direction 1) exposes slot 2.
        // Bars expose slot 1. Never copy or restore one slot into another.
        let live = try board.read()
        guard live.isReminder, live.light == frame.light else { throw DeviceProblem.unverified }
        if sameBank {
            guard live.picture == confirmed.picture else { throw DeviceProblem.external }
        } else {
            guard try board.read() == live else { throw DeviceProblem.unverified }
        }
        confirmed = live
        return true
    }

    public func pulse(on board: BoardIO, dark:[UInt8]) throws {
        guard confirmed.isReminder else { throw DeviceProblem.inactive }
        guard board.location == location else { throw DeviceProblem.port }
        guard ColumnLevels.valid(dark) else { throw DeviceProblem.unsupported }
        try board.columns(from:confirmed,dark:dark)
    }
}
