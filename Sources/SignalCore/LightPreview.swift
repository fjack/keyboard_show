import Foundation

/// A single physical colour for all lit keys.
/// A live preview uses the last confirmed mode and the last successful column
/// transmission. Only a simulation or an unapplied draft advances its own clock.
public struct LightPreview: Equatable, Sendable {
    public let brightness: Int
    public let base: RGB
    public let highlighted: Set<Int>
    public let dark: Set<Int>

    public func color(_ slot:Int) -> RGB {
        if dark.contains(slot) { return RGB(0) }
        return base
    }
    public init(draft frame:Frame, step:Int = 0) {
        brightness = frame.brightness
        base = frame.base
        highlighted = frame.lit
        let first = step.isMultiple(of:2)
        dark = ColumnLevels.unlit(first ? frame.pulseLevels : frame.idleLevels) ?? []
    }

    public init?(confirmed image:BoardImage, active:Frame, levels:[UInt8]?) {
        guard image.isReminder || (image.valid && image.light[0] == 1 && image.light[3] == 7) else { return nil }
        let light = image.light
        brightness = Int(light[2])
        base = RGB(red:light[4],green:light[5],blue:light[6])
        if light[0] == 19 {
            guard let unlit = ColumnLevels.unlit(levels ?? active.idleLevels) else { return nil }
            dark=unlit
            highlighted=active.lit
        } else {
            dark = []
            highlighted = []
        }
    }
}
