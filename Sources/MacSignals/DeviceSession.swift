import Foundation
import SignalCore

public struct DeviceEvent: Sendable {
    public enum Action: String, Sendable { case inventory, check, start, apply, monitor, stop, restore }
    public let action: Action
    public var problem: DeviceProblem?
    public var session: LightingSession?
    public var registry: UInt64?
    public var receipt: Receipt?
    public var verified: Bool = false
    public var changed: Bool = false
    public var duration: TimeInterval = 0
    public init(_ action:Action) { self.action = action }
}

// Invoke only on the serial device queue. Active state is kept in memory and
// released on stop, quit, or process termination. Old journals are read only
// for an explicit legacy recovery, never as a new lighting target.
public final class DeviceSession: @unchecked Sendable {
    private let lock = NSLock()
    private let store: LocalStore
    private let connect: () throws -> BoardIO
    private let clock: () -> Date
    private var active: LightingSession?
    private var lease: LightingLease?
    private var lastLevels: [UInt8]?
    public init(store:LocalStore, connect:@escaping () throws -> BoardIO = { try MK870() },
                clock:@escaping () -> Date = { Date() }) {
        self.store = store
        self.connect = connect
        self.clock = clock
    }
    private func release() {
        active = nil
        lease = nil
        lastLevels = nil
    }
    public func pulse(_ dark:[UInt8]) throws {
        lock.lock()
        defer { lock.unlock() }
        guard let current = active, lease != nil else { throw DeviceProblem.inactive }
        try current.pulse(on:connect(),dark:dark)
        lastLevels = dark
    }
    public func run(_ action:DeviceEvent.Action, frame:Frame? = nil) -> DeviceEvent {
        lock.lock()
        defer { lock.unlock() }
        var result = DeviceEvent(action)
        let start = ProcessInfo.processInfo.systemUptime
        do {
            switch action {
            case .inventory:
                try MK870.inventory()
            case .start:
                guard active == nil else { throw DeviceProblem.busy }
                let claim = try store.claimLighting()
                try store.canStart()
                let board = try connect()
                result.registry = (board as? MK870)?.registry
                let current = try LightingSession(beginningOn:board,now:clock())
                lease = claim
                active = current
                result.session = current
            case .check, .monitor:
                let board = try connect()
                result.registry = (board as? MK870)?.registry
                if let current = active {
                    try current.verify(board)
                    result.session = current
                } else {
                    try store.canStart()
                    guard action == .check else { throw DeviceProblem.inactive }
                    _ = try LightingSession(beginningOn:board,now:clock())
                }
            case .apply:
                guard var current = active, let frame, lease != nil else { throw DeviceProblem.inactive }
                let board = try connect()
                result.registry = (board as? MK870)?.registry
                result.changed = try current.display(frame,on:board)
                if result.changed { lastLevels = frame.idleLevels }
                active = current
                result.session = current
            case .stop:
                // If the last transmitted sample was a pulse, end it at the
                // configured standby level. Never set a mode or write a picture.
                defer { release() }
                if let current = active {
                    result.receipt = Receipt(start:current.started,finish:clock(),
                                             used:current.used,pictures:0,modes:current.modes)
                    if let frame, let lastLevels, lastLevels != frame.idleLevels {
                        let board = try connect()
                        try current.verify(board)
                        try current.pulse(on:board,dark:frame.idleLevels)
                        result.changed = true
                    }
                }
            case .restore:
                guard active == nil else { throw DeviceProblem.busy }
                result.receipt = try store.restore(on:connect(),now:clock())
            }
            result.verified = true
        } catch {
            let problem = (error as? DeviceProblem) ?? .backup
            result.problem = problem
            // A manual change or unconfirmed transaction ends our ownership.
            // There is nothing to replay or roll back on a subsequent launch.
            if !problem.temporary && (action == .apply || action == .monitor || action == .check) {
                release()
            }
        }
        result.duration = ProcessInfo.processInfo.systemUptime - start
        return result
    }
}
