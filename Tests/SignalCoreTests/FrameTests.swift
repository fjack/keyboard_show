import Foundation
import KeyboardHID
import SignalCore

struct FrameTests {
    func testCoordinates(){
        equal(KeyPosition.all.count,87)
        equal(Set(KeyPosition.all.map(\.id)).count,87)
        equal(KeyPosition.supported.map(KeyPosition.label),["PrtSc","ScrLk","Pause"])
        equal(KeyPosition.reminders.map(KeyPosition.label),["PrtSc","Ins","Del","ScrLk","Home","End","Pause","PgUp","PgDn"])
        check(KeyPosition.all.allSatisfy{$0.id<128 && $0.x+$0.width<=18.5})
        for y in Set(KeyPosition.all.map(\.y)) {
            var x=0.0
            for k in KeyPosition.all.filter({$0.y==y}).sorted(by:{$0.x<$1.x}){
                check(k.x >= x)
                x=k.x+k.width
            }
        }
    }
    func testAllFramesAndTransitions() {
        let cfg=Configuration()
        var distinct=Set<[UInt8]>()
        var transitions=0
        func frame(_ mask:Int) -> Frame{
            let active=Set(Origin.allCases.enumerated().compactMap{mask & (1 << $0.offset) == 0 ? nil:$0.element})
            return Frame(cfg,active:active)
        }
        for n in 0..<8 {
            let f=frame(n)
            equal(f.lit.count,3*n.nonzeroBitCount)
            let preview=LightPreview(draft:f)
            let data=KeyPosition.all.flatMap {preview.color($0.id).bytes}
            equal(data.count,87*3)
            equal(stride(from:0,to:data.count,by:3).filter{data[$0...$0+2].contains(where:{$0 != 0})}.count,78+f.lit.count)
            distinct.insert(data)
            for (i,slot) in KeyPosition.supported.enumerated(){
                let next=LightPreview(draft:frame(n ^ (1 << i)))
                equal(KeyPosition.all.filter{preview.color($0.id) != next.color($0.id)}.map(\.id),[slot,slot+1,slot+2])
                equal(preview.color(slot),(n & (1<<i))==0 ? RGB(0) : cfg.base)
                transitions+=1
            }
        }
        equal(distinct.count,8);equal(transitions,24)
    }
}
