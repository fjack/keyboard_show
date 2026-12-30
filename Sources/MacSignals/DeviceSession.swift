import Foundation
import SignalCore

public struct DeviceEvent: Sendable {
    public enum Action: String, Sendable { case inventory, check, start, apply, monitor, restore }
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

// Invoke only on the serial device queue. Independent reads of current storage
// and device state prevent a second process or an Fn change being overwritten.
public final class DeviceSession: @unchecked Sendable {
    // The lock also serializes injected board factories and all journal access.
    private let lock = NSLock()
    private let store: LocalStore
    private let connect: () throws -> BoardIO
    private let clock: () -> Date
    private var active: LightingSession?
    public init(store:LocalStore, connect:@escaping () throws -> BoardIO = { try MK870() },
                clock:@escaping () -> Date = { Date() }) {
        self.store = store
        self.connect = connect
        self.clock = clock
    }
    public func pulse(_ dark:[UInt8]) throws {
        lock.lock()
        defer { lock.unlock() }
        let board = try connect()
        guard let current = active, try store.session() == current else { throw DeviceProblem.pending }
        try current.pulse(on:board,dark:dark)
    }
    public func run(_ action:DeviceEvent.Action, frame:Frame? = nil) -> DeviceEvent {
        lock.lock()
        defer { lock.unlock() }
        var result = DeviceEvent(action)
        let start = ProcessInfo.processInfo.systemUptime
        do {
            if action == .inventory {
                try MK870.inventory()
            } else {
                let board = try connect()
                result.registry = (board as? MK870)?.registry
                let now = clock()
                let journal = try store.session()
                result.session = journal
                switch action {
                case .inventory: break
                case .start:
                    guard active == nil else { throw DeviceProblem.pending }
                    let current = try store.begin(on:board,now:now)
                    active = current
                    result.session = current
                case .check, .monitor:
                    if let current = active {
                        guard journal == current else { throw DeviceProblem.pending }
                        try current.verify(board)
                    } else if journal != nil {
                        throw DeviceProblem.pending
                    } else {
                        _ = try LightingSession(beginningOn:board,now:now)
                    }
                case .apply:
                    guard var current = active, let frame, current == journal else { throw DeviceProblem.pending }
                    result.changed = try current.display(frame,on:board,now:now,persist:store.record)
                    active = current
                    result.session = current
                case .restore:
                    guard let journal else { throw DeviceProblem.inactive }
                    if let active, active.started != journal.started { throw DeviceProblem.pending }
                    result.receipt = try store.restore(on:board,now:now)
                    active = nil
                    result.session = nil
                }
                result.verified = true
            }
        } catch {
            result.problem = (error as? DeviceProblem) ?? .backup
            // Initial open failures do not license a write. An interrupted
            // transaction leaves a durable journal for explicit recovery.
            if let pending = try? store.session() {
                result.session = pending
                if pending.intent != nil && action == .apply { active = nil }
            }
        }
        result.duration = ProcessInfo.processInfo.systemUptime - start
        return result
    }
}
