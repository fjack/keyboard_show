import Foundation

/// Separates changes to the persistent lighting mode from temporary column
/// samples. One sample describes all three columns. No timer ever queues a picture.
public struct Effects: Sendable {
    private let bright: [UInt8] = [0,0,0]
    private var active = Set<Origin>()
    private var settings: Configuration?
    private var last: [UInt8]?
    public private(set) var due: TimeInterval = 0
    public private(set) var revision: UInt64 = 0
    public private(set) var target: Frame?
    public private(set) var flashing: [UInt8] = [0,0,0]
    public var idleLevels:[UInt8] {
        settings?.idleLevels ?? bright
    }
    public var isBlinking:Bool { flashing != bright }
    public init() {}

    public mutating func update(_ cfg:Configuration, active sources:Set<Origin>) {
        let current = sources.intersection(cfg.enabled)
        guard settings != cfg || active != current else { return }
        active = current
        settings = cfg
        target = Frame(cfg,active:[])
        flashing = Frame(cfg,active:active).columns
        invalidate()
    }

    public mutating func invalidate() {
        revision &+= 1
        last = nil
        due = 0
    }

    public func next(at now:TimeInterval, confirmed:BoardImage) -> [UInt8]? {
        guard let target, target.light == confirmed.light, now >= due else { return nil }
        let idle = idleLevels
        guard isBlinking else { return last == idle ? nil : idle }
        let pulse = Frame.pulse(flashing,idle:idle,darkStandby:target.darkStandby)
        return last == pulse ? idle : pulse
    }

    public mutating func delivered(_ levels:[UInt8], revision sent:UInt64, at time:TimeInterval) {
        guard sent == revision, let cfg = settings else { return }
        last = levels
        due = time + cfg.tempo.halfPeriod
    }
}
