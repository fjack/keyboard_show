import Foundation

public struct RGB: Equatable, Codable, Hashable, Sendable {
    public var red, green, blue: UInt8
    public init(_ value:UInt32) {
        red=UInt8(truncatingIfNeeded:value >> 16)
        green=UInt8(truncatingIfNeeded:value >> 8)
        blue=UInt8(truncatingIfNeeded:value)
    }
    public init(red:UInt8, green:UInt8, blue:UInt8) {
        self.red=red; self.green=green; self.blue=blue
    }
    public var hex:String { String(format:"#%02X%02X%02X",red,green,blue) }
    public var bytes:[UInt8] {[red,green,blue]}
    public static let ice = RGB(0x66D9FF)
    public static let white = RGB(0xFFFFFF)
}

public struct KeyPosition: Equatable, Identifiable, Sendable {
    public let id:Int
    public let name:String
    public let x,y,width:Double
    public static let all:[KeyPosition] = {
        var a=[KeyPosition]()
        func row(_ index:Int,_ items:[String],_ widths:[Int:Double]=[:],x:Double=0){
            var cursor=x
            for (n,item) in items.enumerated() {
                let w=widths[n] ?? 1
                defer { cursor+=w }
                if item.isEmpty {continue}
                let pair=item.split(separator:":",maxSplits:1)
                let col=Int(pair[0])!
                let pos=col*6+index
                a.append(KeyPosition(id:pos,name:String(pair[1]),x:cursor,y:Double(index)+(index==0 ? 0 : 0.44),width:w))
            }
        }
        row(0,["0:Esc","","2:F1","3:F2","4:F3","5:F4","","6:F5","7:F6","8:F7","9:F8","","10:F9","11:F10","12:F11","13:F12"],[6:0.5,11:0.5])
        row(0,["14:PrtSc","15:ScrLk","16:Pause"],x:15.5)
        row(1,["0:`","1:1","2:2","3:3","4:4","5:5","6:6","7:7","8:8","9:9","10:0","11:-","12:=","13:Backspace"],[13:2])
        row(1,["14:Ins","15:Home","16:PgUp"],x:15.5)
        row(2,["0:Tab","1:Q","2:W","3:E","4:R","5:T","6:Y","7:U","8:I","9:O","10:P","11:[","12:]","13:\\"],[0:1.5,13:1.5])
        row(2,["14:Del","15:End","16:PgDn"],x:15.5)
        row(3,["0:Caps","1:A","2:S","3:D","4:F","5:G","6:H","7:J","8:K","9:L","10:;","11:'","13:Enter"],[0:1.75,12:2.25])
        row(4,["0:Shift","2:Z","3:X","4:C","5:V","6:B","7:N","8:M","9:,","10:.","11:/","12:Shift"],[0:2.25,11:2.75])
        row(4,["13:↑"],x:16.5)
        row(5,["0:Ctrl","2:Opt","3:Cmd","4:Space","5:Cmd","6:Fn","11:Menu","7:Ctrl"],[0:1.25,1:1.25,2:1.25,3:6.25,4:1.25,5:1.25,6:1.25,7:1.25])
        row(5,["8:←","9:↓","10:→"],x:15.5)
        return a
    }()
    public static let supported=[84,90,96]
    public static let reminders = supported.flatMap { [$0,$0+1,$0+2] }
    public static func column(_ key:Int) -> Int? {
        supported.first { (0...2).contains(key - $0) }
    }
    public static func keys(_ anchor:Int, count:Int=3) -> [Int] {
        guard supported.contains(anchor), (1...3).contains(count) else { return [] }
        return Array(anchor..<(anchor+count))
    }
    public static func names(_ anchor:Int, count:Int=3) -> String {
        keys(anchor,count:count).map(label).joined(separator:" · ")
    }
    public static func label(_ slot:Int)->String {all.first{$0.id==slot}?.name ?? "—"}
}

public struct Rule: Codable,Equatable,Sendable {
    public var enabled:Bool
    public var position:Int
    public init(_ slot:Int,enabled:Bool=true){self.position=slot;self.enabled=enabled}
}

// Older versions stored "steady" or "attention". They are accepted only
// by the configuration migration, never by the running effect engine.
public enum Effect:String, Codable, CaseIterable, Sendable {
    case blink
    public var title:String { "单色闪烁" }
}

public enum Tempo:String, Codable, CaseIterable, Sendable {
    case slow, normal, brisk
    public var title:String {
        switch self { case .slow: return "舒缓"; case .normal: return "标准"; case .brisk: return "醒目" }
    }
    public var halfPeriod:TimeInterval {
        switch self { case .slow: return 1; case .normal: return 0.65; case .brisk: return 0.45 }
    }
}

public struct Configuration: Codable,Equatable,Sendable {
    public var version=2
    public var base=RGB.white
    public var brightness=4
    public private(set) var effect:Effect = .blink
    public var tempo:Tempo = .normal
    public var keyCount:Int = 3
    public var idleDark = true {
        didSet { if !idleDark { arrowMask = ArrowLight.allOn } }
    }
    public var arrowMask = ArrowLight.allOn
    public var darkStandby: Bool { idleDark }
    // The three virtual bars fill bottom-up. With a dark idle block the
    // bottom one or two keys light up first. With a lit block the top dims.
    public func reminderKeys(_ position:Int) -> [Int] {
        let keys = KeyPosition.keys(position)
        guard (1...3).contains(keyCount) else { return [] }
        return Array(darkStandby ? keys.suffix(keyCount) : keys.prefix(keyCount))
    }
    public func names(_ position:Int) -> String {
        reminderKeys(position).map(KeyPosition.label).joined(separator:" · ")
    }
    public var rules:[Origin:Rule]=[
        .codex: Rule(84),
        .feishu: Rule(90),
        .wechat: Rule(96)
    ]
    public init(){}
    private enum CodingKeys:String,CodingKey {
        case version, base, brightness, effect, tempo, keyCount, idleDark, arrowMask, rules
    }
    public init(from decoder:Decoder) throws {
        let d = try decoder.container(keyedBy:CodingKeys.self)
        let schema = try d.decode(Int.self,forKey:.version)
        guard (1...2).contains(schema) else {
            throw DecodingError.dataCorruptedError(forKey:.version,in:d,debugDescription:"Unknown settings version")
        }
        base = try d.decode(RGB.self,forKey:.base)
        brightness = try d.decode(Int.self,forKey:.brightness)
        rules = try d.decode([Origin:Rule].self,forKey:.rules)
        // Early preferences had no effect, tempo or column length. Ignore obsolete per-app colours.
        let old = try d.decodeIfPresent(String.self,forKey:.effect) ?? "blink"
        guard ["blink","attention","steady"].contains(old) else {
            throw DecodingError.dataCorruptedError(forKey:.effect,in:d,debugDescription:"Unknown effect")
        }
        if old == "steady" && base == RGB(0) { base = .white }
        tempo = try d.decodeIfPresent(Tempo.self,forKey:.tempo) ?? .normal
        keyCount = try d.decodeIfPresent(Int.self,forKey:.keyCount) ?? 3
        arrowMask = try d.decodeIfPresent(UInt8.self,forKey:.arrowMask) ?? ArrowLight.allOn
        idleDark = try d.decodeIfPresent(Bool.self,forKey:.idleDark) ?? (old == "blink")
    }
    public var valid:Bool {
        version==2 && validArrowSetting && (1...4).contains(brightness) && (1...3).contains(keyCount)
        && base != RGB(0)
        && rules.count==3 && Set(rules.values.map(\.position))==Set(KeyPosition.supported)
    }
    public var enabled:Set<Origin>{Set(rules.compactMap{$0.value.enabled ? $0.key : nil})}
    public mutating func move(_ o:Origin,to slot:Int){
        guard let slot = KeyPosition.column(slot),let old=rules[o]?.position,old != slot,
              let other=rules.first(where:{$0.value.position==slot})?.key else{return}
        rules[other]?.position=old;rules[o]?.position=slot
    }

}

public struct Frame: Equatable, Sendable {
    public let base:RGB
    public let brightness:Int
    public let lit:Set<Int>
    public let darkStandby:Bool
    public let idleLevels:[UInt8]
    public var columns: [UInt8] {
        KeyPosition.supported.map { anchor in
            UInt8(KeyPosition.keys(anchor).filter{lit.contains($0)}.count)
        }
    }
    public var pulseLevels:[UInt8] {
        Self.pulse(columns, idle:idleLevels, darkStandby:darkStandby)
    }
    public static func pulse(_ counts:[UInt8],idle:[UInt8],darkStandby:Bool) -> [UInt8] {
        if !darkStandby {return counts}
        return zip(counts,idle).map{ count,resting in count == 0 ? resting : 3 - min(3,count) }
    }
    public init(_ settings:Configuration, active:Set<Origin>, simulated:Bool=false){
        base=settings.base
        brightness=settings.brightness
        darkStandby=settings.darkStandby
        idleLevels=settings.idleLevels
        var current=Set<Int>()
        for o in active {
            if let r=settings.rules[o], r.enabled || simulated {
                current.formUnion(settings.reminderKeys(r.position))
            }
        }
        lit=current
    }
    public var light:[UInt8] { [19,2,UInt8(clamping:brightness),4]+base.bytes }
    public static var factoryPicture:[UInt8] {
        var data=[UInt8](repeating:0,count:384)
        for i in [9,14,15,21,53,59,65,82]{data[i*3+1]=200;data[i*3+2]=200}
        return data
    }
    // Restore only this verified factory snapshot. There is no picture builder.
    public static let ice:[UInt8] = [1,2,4,7,102,217,255]
}
