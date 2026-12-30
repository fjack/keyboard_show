import Foundation
import KeyboardHID
import SignalCore

public struct Sample: Sendable {
    public let at: Date
    public let readings: [Origin: Reading]
    public let secure: Bool
    public let durationMS: Double
    private static func readStates(_ enabled: Set<Origin>) -> [Origin: Reading] {
        var values = DockSignals.read(enabled).mapValues(\.state)
        values[.codex] = enabled.contains(.codex) ? CodexSignals.read() : .disabled
        return values
    }
    /// macOS can briefly report that *every* running app disappeared. Do not
    /// clear an unread indication on one such poll. The next regular sample
    /// confirms genuine exits. A positive read or explicit clear always wins.
    public static func confirmClosures(_ first: [Origin:Reading],
                                       previouslyRunning: Set<Origin>,
                                       retry: () -> [Origin:Reading]) -> [Origin:Reading] {
        let missing = previouslyRunning.filter { first[$0] == .closed }
        guard missing.count >= 2 else { return first }
        var latest = retry()
        let stillMissing = previouslyRunning.filter { latest[$0] == .closed }
        if stillMissing.count >= 2 {
            for origin in stillMissing { latest[origin] = .unknown(.unavailable) }
        }
        return latest
    }
    public static func collect(_ enabled: Set<Origin>, previouslyRunning: Set<Origin> = []) -> Sample {
        let started = ProcessInfo.processInfo.systemUptime
        let values = confirmClosures(readStates(enabled), previouslyRunning: previouslyRunning) {
            Thread.sleep(forTimeInterval: 0.15)
            return readStates(enabled)
        }
        return Sample(at: Date(), readings: values, secure: ks_secure() != 0,
                      durationMS: (ProcessInfo.processInfo.systemUptime - started) * 1000)
    }
}

// Retained in memory. No individual messages or numbers from badge labels.
public struct Statistics: Sendable {
    public var samples = 0
    public var blocked = 0
    public var changes: [Origin:Int] = [:]
    public var unavailable: [Origin:Int] = [:]
    public var maxReadMS: Double = 0
    public var maxGap: Double = 0
    public var longGaps = 0
    public var totalReadMS: Double = 0
    public var gapsOverFive = 0
    public var last: Date?
    private var known: [Origin:Bool] = [:]
    public init() {}
    public mutating func record(_ sample: Sample) {
        if let last {
            let gap = sample.at.timeIntervalSince(last)
            maxGap = max(maxGap, gap)
            if gap > 5 { gapsOverFive += 1 }
            if gap > 10 { longGaps += 1 }
        }
        last = sample.at
        samples += 1
        maxReadMS = max(maxReadMS, sample.durationMS)
        totalReadMS += sample.durationMS
        if sample.secure { blocked += 1 }
        for (o,v) in sample.readings {
            switch v {
            case .unknown: unavailable[o,default:0] += 1
            case .disabled, .closed: known[o] = nil
            case .active, .clear, .syncing:
                if let old = known[o], old != (v == .active) { changes[o,default:0] += 1 }
                known[o] = v == .active
            }
        }
    }
    public var report: String {
        let summary = String(format:"samples=%d secure=%d mean_ms=%.1f max_ms=%.1f max_gap_s=%.1f gaps_over_5s=%d gaps_over_10s=%d",
                             samples,blocked,totalReadMS/Double(max(samples,1)),maxReadMS,maxGap,gapsOverFive,longGaps)
        return summary + " " + Origin.allCases.map {
            "\($0.rawValue)_changes=\(changes[$0, default: 0]) \($0.rawValue)_unknown=\(unavailable[$0,default:0])"
        }.joined(separator:" ")
    }
}
