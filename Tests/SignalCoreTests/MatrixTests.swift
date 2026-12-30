import Foundation
import SignalCore

// Exhaust all 6 source placements and 8 source-enable masks at every brightness.
func matrixChecks() throws {
    var combinations = 0
    var checksum = 0
    var colorsCorrect = true
    var projectionCorrect = true
    var valid = true
    let origins = Origin.allCases
    func group(_ mask:Int) -> Set<Origin> {
        Set(origins.enumerated().compactMap{ mask & (1 << $0.offset) != 0 ? $0.element : nil })
    }
    let slots = KeyPosition.supported
    let allIDs = Set(KeyPosition.all.map(\.id))
    for a in slots {
        for b in slots where a != b {
            let c = slots.first { $0 != a && $0 != b }!
            for count in 1...3 { for brightness in 1...4 {
                for enabledMask in 0..<8 {
                    var cfg = Configuration()
                    cfg.idleDark = false
                    cfg.brightness = brightness; cfg.keyCount = count
                    cfg.move(.codex,to:a)
                    cfg.move(.feishu,to:b)
                    for o in origins { cfg.rules[o]?.enabled = group(enabledMask).contains(o) }
                    valid = valid && cfg.valid && origins.map{cfg.rules[$0]!.position} == [a,b,c]
                    let base = RGB(0x445566)
                    cfg.base = base
                    let enabled = group(enabledMask)
                    let activeOnly = Dictionary(uniqueKeysWithValues:origins.map{ (cfg.rules[$0]!.position,$0) })
                    for activeMask in 0..<8 {
                        let active = group(activeMask)
                        let expected = active.intersection(enabled)
                        let frame = Frame(cfg,active:active)
                        let simulation = Frame(cfg,active:active,simulated:true)
                        let view = LightPreview(draft:frame)
                        projectionCorrect = projectionCorrect && frame.lit.count == expected.count * count
                        projectionCorrect = projectionCorrect && simulation.lit.count == active.count * count
                        projectionCorrect = projectionCorrect && frame.light[0] == 19 && frame.light[3] == 4
                        projectionCorrect = projectionCorrect && Int(frame.light[2]) == brightness
                        for i in 0..<128 {
                            let target:RGB
                            if let anchor = KeyPosition.column(i), i-anchor<count, let o = activeOnly[anchor], expected.contains(o) { target = RGB(0) }
                            else { target = allIDs.contains(i) ? base : RGB(0) }
                            let actual = allIDs.contains(i) ? view.color(i) : RGB(0)
                            colorsCorrect = colorsCorrect && actual == target
                            checksum += 1
                        }
                        combinations += 1
                    }
                }
            }
        }
    }
    }
    equal(combinations,4608)
    equal(checksum,589824)
    check(valid); check(projectionCorrect); check(colorsCorrect)
}
