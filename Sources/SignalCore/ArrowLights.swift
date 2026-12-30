import Foundation

public enum ArrowLight:Int,CaseIterable,Identifiable,Sendable {
    case up=82, left=53, down=59, right=65
    public var id:Int {rawValue}
    public var name:String { KeyPosition.label(rawValue) }
    public var bit:UInt8 {
        switch self{case .up:return 1; case .left:return 2; case .down:return 4; case .right:return 8}
    }
    public static let allOn:UInt8 = 15
    public static let positions = Set(allCases.map(\.rawValue))
    public static func dark(_ mask:UInt8) -> Set<Int> {
        Set(allCases.compactMap { $0.bit & mask == 0 ? $0.rawValue : nil })
    }
}
/// Each of the three visualizer bars fills from the bottom upwards. A blank
/// row separates the navigation keys from the arrows. The middle bar covers
/// both down and up, in that order. Use canonical levels for the gaps.
public enum ColumnLevels {
    public static func valid(_ dark:[UInt8]) -> Bool {
        dark.count == 3 && dark.enumerated().allSatisfy{ i,d in
            d <= 3 || d == 6 || (i == 1 && d == 5)
        }
    }
    public static func unlit(_ dark:[UInt8]) -> Set<Int>? {
        guard valid(dark) else {return nil}
        var keys=Set<Int>()
        for (anchor,count) in zip(KeyPosition.supported,dark) {
            keys.formUnion(KeyPosition.keys(anchor,count:min(3,Int(count))))
        }
        if dark[0]==6 {keys.insert(ArrowLight.left.id)}
        if dark[1]>=5 {keys.insert(ArrowLight.up.id)}
        if dark[1]==6 {keys.insert(ArrowLight.down.id)}
        if dark[2]==6 {keys.insert(ArrowLight.right.id)}
        return keys
    }
}
public extension Configuration {
    var validArrowSetting:Bool {
        arrowMask <= ArrowLight.allOn && (idleDark || arrowMask == ArrowLight.allOn) &&
        (!arrowOn(.up) || arrowOn(.down))
    }
    var idleLevels:[UInt8] {
        guard idleDark else {return [0,0,0]}
        return [arrowOn(.left) ? 3:6, arrowOn(.up) ? 3:(arrowOn(.down) ? 5:6), arrowOn(.right) ? 3:6]
    }
    func arrowOn(_ arrow:ArrowLight) -> Bool { arrowMask & arrow.bit != 0 }
    mutating func setArrows(on:Bool) {
        if !on {idleDark=true}
        arrowMask=on ? ArrowLight.allOn:0
    }
    mutating func setArrow(_ arrow:ArrowLight,on:Bool) {
        if on {
            arrowMask |= arrow.bit
            if arrow == .up {arrowMask |= ArrowLight.down.bit}
        } else {
            idleDark=true
            arrowMask &= ~arrow.bit
            if arrow == .down {arrowMask &= ~ArrowLight.up.bit}
        }
    }
}
