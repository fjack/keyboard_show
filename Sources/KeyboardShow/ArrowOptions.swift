import SignalCore
import SwiftUI

/// Uses only the draft. Several edits become one lighting change on Apply.
struct ArrowMaster:View {
    @ObservedObject var model:ShowModel
    var body:some View {
        let count = model.draft.arrowMask.nonzeroBitCount
        HStack(spacing:8) {
            Text("方向灯待机").font(.system(size:12,weight:.medium))
            if count > 0 && count < 4 {
                Text("\(count)/4").font(.system(size:11,weight:.medium,design:.rounded)).foregroundStyle(Color(0xB6C5D6))
            }
            Toggle("全部方向灯待机",isOn:Binding(get:{model.draft.arrowMask != 0},set:{
                model.draft.setArrows(on:$0)
            })).toggleStyle(.switch).labelsHidden().controlSize(.small).tint(Color.action)
                .disabled(model.locked)
        }.padding(.horizontal,10).frame(height:30).background(.black.opacity(0.25),in:RoundedRectangle(cornerRadius:10))
            .help("关掉方向灯会让上方九键待机熄灭。点键盘图上的箭头可单独调节。同列有提醒时方向灯跟随亮起。")
    }
}

struct ArrowOptions:View {
    @ObservedObject var model:ShowModel
    var body:some View {
        HStack(spacing:7) {
            OptionLabel(title:"方向灯待机",note:"关灯时九键也会待机熄灭。提醒时同列方向灯亮起。↑ 亮时 ↓ 也亮。")
            Spacer()
            ForEach(ArrowLight.allCases) { arrow in
                let on = model.draft.arrowOn(arrow)
                Button { model.draft.setArrow(arrow,on:!on) } label:{
                    Text(arrow.name).font(.system(size:16,weight:.medium))
                        .foregroundStyle(on ? Color.white : Color.mutedInk)
                        .frame(width:36,height:27).background(on ? Color.action : Color(0xEBEFF4),in:RoundedRectangle(cornerRadius:6))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .accessibilityLabel(arrow.name+" 方向灯").accessibilityValue(on ? "亮":"灭")
                    .accessibilityAddTraits(on ? .isSelected : [])
            }
            Divider().frame(height:23).padding(.horizontal,6)
            Button("全亮") {model.draft.setArrows(on:true)}.buttonStyle(ActionStyle()).disabled(model.draft.arrowMask == ArrowLight.allOn)
            Button("全灭") {model.draft.setArrows(on:false)}.buttonStyle(ActionStyle()).disabled(model.draft.arrowMask == 0)
        }.frame(height:58).disabled(model.locked)
    }
}
