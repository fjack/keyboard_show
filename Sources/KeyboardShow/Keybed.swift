import SwiftUI
import AppKit
import SignalCore

// Use the property-wrapper spelling on CLT-only machines without SwiftUIMacros.
typealias ViewState<Value> = SwiftUI.State<Value>

extension RGB {
    var color: Color { Color(.sRGB,red:Double(red)/255,green:Double(green)/255,blue:Double(blue)/255,opacity:1) }
    init?(_ color: Color) {
        guard let c = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        self.init(red:UInt8(clamping:Int((c.redComponent*255).rounded())),
                  green:UInt8(clamping:Int((c.greenComponent*255).rounded())),
                  blue:UInt8(clamping:Int((c.blueComponent*255).rounded())))
    }
}

extension Color {
    init(_ code: UInt32) { self = RGB(code).color }
    static let ink = Color(0x172334)
    static let mutedInk = Color(0x667485)
    static let card = Color.white
    static let page = Color(0xF4F6F9)
    static let stroke = Color(0xDFE4EB)
    static let action = Color(0x2764D9)
    static let good = Color(0x127456)
    static let amber = Color(0xA95B0C)
}

struct Keybed: View, Equatable {
    var frame: LightPreview
    var hovered: Int?
    static let height: CGFloat = 6.44
    static let width: CGFloat = 18.5

    var body: some View {
        Canvas(opaque:false,rendersAsynchronously:false) { ctx, size in
            let unit = min(size.width/Self.width,size.height/Self.height)
            let bar = CGFloat(frame.brightness)/4
            for key in KeyPosition.all {
                let hull = CGRect(x:key.x*unit+2,y:key.y*unit+1.5,width:key.width*unit-4,height:unit-3.5)
                let top = CGRect(x:hull.minX+1.6,y:hull.minY+0.8,width:hull.width-3.2,height:hull.height-4.6)
                let center = CGPoint(x:top.midX,y:top.midY)
                let active = frame.highlighted.contains(key.id)
                let off = frame.dark.contains(key.id)
                let rgb = frame.color(key.id)
                let led = off ? Color(0x050A12) : rgb.color
                let lit = active && !off
                let hover = hovered != nil && (key.id == hovered || KeyPosition.column(key.id) == hovered)
                let face = Path(roundedRect:top,cornerRadius:5.4,style:.continuous)
                let edge = Path(roundedRect:hull,cornerRadius:6.7,style:.continuous)
                let contact = Path(roundedRect:hull.offsetBy(dx:0,dy:1.6),cornerRadius:6.7,style:.continuous)
                if lit || hover {
                    let glow = Path(ellipseIn:top.insetBy(dx:-12,dy:-12))
                    ctx.fill(glow,with:.radialGradient(Gradient(colors:[led.opacity(0.65*bar),led.opacity(0)]),
                                                      center:center,startRadius:5,endRadius:top.height/2+11))
                }
                ctx.fill(contact,with:.color(.black.opacity(0.6)))
                ctx.fill(edge,with:.linearGradient(Gradient(colors:[Color(0x435061),Color(0x273140),Color(0x172433)]),
                                                   startPoint:CGPoint(x:center.x,y:hull.minY),endPoint:CGPoint(x:center.x,y:hull.maxY)))
                ctx.fill(edge,with:.color(led.opacity((lit ? 0.78 : 0.20)*bar)))
                ctx.fill(face,with:.linearGradient(Gradient(colors:[Color(0x394352),Color(0x252F3E)]),
                                                   startPoint:CGPoint(x:center.x,y:top.minY),endPoint:CGPoint(x:center.x,y:top.maxY)))
                ctx.fill(face,with:.color(led.opacity((lit ? 0.89 : 0.032)*bar)))
                if off {
                    ctx.fill(edge,with:.color(Color(0x101822)))
                    ctx.fill(face,with:.color(Color(0x192331)))
                }
                ctx.stroke(face,with:.color((lit ? led : .white).opacity(lit ? 0.95 : 0.12)),lineWidth:0.8)
                var glint = Path()
                glint.move(to:CGPoint(x:top.minX+5,y:hull.maxY-1.7))
                glint.addLine(to:CGPoint(x:top.maxX-5,y:hull.maxY-1.7))
                ctx.stroke(glint,with:.color(led.opacity((lit ? 0.92 : 0.50)*bar)),
                           style:StrokeStyle(lineWidth:1.2,lineCap:.round))
                if hover { ctx.stroke(edge,with:.color(.white),lineWidth:1.6) }
                let darkLabel = lit && bar * Double(Int(rgb.red)*3+Int(rgb.green)*6+Int(rgb.blue))/10.0 > 112
                let legend = off ? Color(0x778495) : (darkLabel ? Color(0x112032) : (lit ? .white : led.opacity(0.26+0.74*bar)))
                if key.name == "Space" {
                    ctx.fill(Path(roundedRect:CGRect(x:center.x-19,y:center.y+1,width:38,height:2.3),cornerRadius:1.1),with:.color(legend))
                } else {
                    let font: CGFloat = key.name.count > 3 && key.width == 1 ? 9.5 : (key.name.count > 1 ? 11.4 : 13)
                    let text = Text(key.name).font(.system(size:font*unit/45,weight:lit ? .bold : .medium,design:.rounded))
                        .foregroundStyle(legend)
                    ctx.draw(text,at:center)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

private struct LiveKeys: View {
    let image: BoardImage
    let active: Frame
    let hovered: Int?
    @ObservedObject var sent: ColumnPreview
    var body: some View {
        if let view = LightPreview(confirmed:image,active:active,levels:sent.levels) {
            Keybed(frame:view,hovered:hovered).equatable()
        }
    }
}

struct KeyboardPreview: View {
    @ObservedObject var model: ShowModel
    @ViewState private var hover: Int? = nil
    @ViewState private var began = Date()
    private var preview:Frame { model.preview }
    private var dynamic:Bool { !preview.lit.isEmpty }
    @ViewBuilder private var surface: some View {
        let spec = preview
        let tempo = model.draft.tempo.halfPeriod
        if let image = model.liveImage {
            LiveKeys(image:image,active:spec,hovered:hover,sent:model.columnPreview)
        } else if dynamic && !model.snapshot {
            TimelineView(.periodic(from:began,by:tempo)) { context in
                let step = Int(max(0,context.date.timeIntervalSince(began))/tempo)
                Keybed(frame:LightPreview(draft:spec,step:step),hovered:hover).equatable()
            }
        } else {
            Keybed(frame:LightPreview(draft:spec,step:spec.darkStandby ? 0 : 1),hovered:hover).equatable()
        }
    }
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius:18,style:.continuous)
                .fill(LinearGradient(colors:[Color(0x202A3A), Color(0x111B29)],startPoint:.topLeading,endPoint:.bottomTrailing))
            RadialGradient(colors:[model.draft.base.color.opacity(0.12),.clear],
                           center:UnitPoint(x:0.55,y:0.82),startRadius:15,endRadius:450)
                .clipShape(RoundedRectangle(cornerRadius:18))
            VStack(spacing:13) {
                HStack(spacing:10) {
                    Text("MK870").font(.system(size:17,weight:.bold,design:.rounded))
                    Circle().fill(model.connected && model.hardwareError == nil ? Color(0x53DFAB) : Color(0xFFC470)).frame(width:6,height:6)
                    Text(model.connected ? "USB 有线  ·  87 键" : "屏幕预览  ·  87 键")
                        .font(.system(size:12,weight:.medium)).foregroundStyle(Color(0xB6C5D6))
                    Spacer()
                    if !model.simulation {
                        HStack(spacing:8) {
                            Image(systemName:"waveform").foregroundStyle(Color(0x91B7F2))
                            Text("单色闪烁").font(.system(size:12,weight:.semibold))
                            Divider().frame(height:12).overlay(.white.opacity(0.25))
                            Text("提醒不保存灯图").font(.system(size:12)).foregroundStyle(Color(0xBBCBE0))
                        }.padding(.horizontal,13).frame(height:30).background(.black.opacity(0.25),in:RoundedRectangle(cornerRadius:10))
                        .help("切换到提醒模式、更改灯色或亮度会保存模式。提醒只发临时信号，退出时保留待机灯光。")
                        Spacer()
                        ArrowMaster(model:model)
                    }
                    if model.simulation {
                        Button(model.simulated.count == 3 ? "全部熄灭" : "全部点亮") {
                            model.simulated = model.simulated.count == 3 ? [] : Set(Origin.allCases)
                        }.buttonStyle(.plain).font(.system(size:12)).foregroundStyle(Color(0xD7E3F4))
                        Text("仅屏幕").font(.system(size:11,weight:.medium)).foregroundStyle(Color(0x99A9BD)).padding(.trailing,5)
                        Text(model.draft.effect.title).font(.system(size:12)).foregroundStyle(Color(0xC3D2E2))
                    }
                    HStack(spacing:3) {
                        previewMode(false,"实时")
                        previewMode(true,"模拟")
                    }.padding(3).background(.black.opacity(0.25),in:RoundedRectangle(cornerRadius:10))
                }.foregroundStyle(.white).padding(.horizontal,2)
                GeometryReader { geo in
                    let unit = min(geo.size.width/Keybed.width,geo.size.height/Keybed.height)
                    ZStack(alignment:.topLeading) {
                        surface
                            .onChange(of:preview) { _,_ in began = Date() }
                            .onChange(of:model.simulation) { _,_ in began = Date() }
                        ForEach(KeyPosition.reminders,id:\.self) { slot in
                            keyButton(slot,unit:unit)
                        }
                        if !model.simulation {
                            ForEach(ArrowLight.allCases) { arrow in
                                arrowButton(arrow,unit:unit)
                            }
                        }
                    }
                    .frame(width:unit*Keybed.width,height:unit*Keybed.height)
                    .padding(8)
                    .background(Color(0x0B121C),in:RoundedRectangle(cornerRadius:13,style:.continuous))
                    .overlay(RoundedRectangle(cornerRadius:13,style:.continuous).stroke(.white.opacity(0.10)))
                    .shadow(color:.black.opacity(0.36),radius:8,y:6)
                    .position(x:geo.size.width/2,y:geo.size.height/2)
                }.padding(.horizontal,7).padding(.vertical,7)
            }.padding(.horizontal,24).padding(.top,14).padding(.bottom,21)
        }
        .frame(height:381)
    }
    private func hint(_ slot:Int) -> String {
        if model.simulation { return "切换 " + KeyPosition.label(slot) + " 的模拟提醒" }
        if model.locked { return "当前正在核对灯光" }
        let extra = KeyPosition.supported.contains(slot) ? "。右键设置按键启动。" : ""
        return "把 " + model.selected.name + " 分配到 " + KeyPosition.label(slot) + " 所在的列，自动互换" + extra
    }
    private func keyButton(_ slot:Int,unit:CGFloat) -> some View {
        let anchor = KeyPosition.column(slot)!
        let key = KeyPosition.all.first(where:{$0.id == slot})!
        return Button {
            if model.simulation {
                if let o = model.draft.rules.first(where:{$0.value.position == anchor})?.key { toggle(o) }
            } else {
                model.draft.move(model.selected,to:slot)
            }
        } label: { Color.clear.frame(width:unit,height:unit).contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .disabled(!model.simulation && model.locked)
            .contextMenu {
                if let shortcut = LaunchKey.allCases.first(where: {$0.position == slot}) {
                    Button("设置 " + shortcut.label + " 启动应用…") {
                        model.shortcuts.focused = shortcut
                        model.screen = .shortcuts
                    }
                }
            }
            .help(hint(slot))
            .accessibilityLabel(KeyPosition.label(slot))
            .onHover { inside in hover = inside ? anchor : nil }
            .offset(x:CGFloat(key.x)*unit,y:CGFloat(key.y)*unit)
    }
    private func arrowButton(_ arrow:ArrowLight,unit:CGFloat) -> some View {
        let key = KeyPosition.all.first(where:{$0.id == arrow.id})!
        let enabled = !model.locked
        let title = (model.draft.arrowOn(arrow) ? "关闭 " : "点亮 ") + arrow.name + " 待机灯"
        return Button {
            model.draft.setArrow(arrow,on:!model.draft.arrowOn(arrow))
        } label: {
            Color.clear.frame(width:unit,height:unit).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!enabled)
        .help(title + "。关闭时九键待机熄灭，同列有提醒时跟随闪烁。").accessibilityLabel(title)
        .onHover { inside in hover = inside && enabled ? arrow.id : nil }
        .offset(x:CGFloat(key.x)*unit,y:CGFloat(key.y)*unit)
    }
    private func previewMode(_ simulation:Bool,_ text:String) -> some View {
        let on = simulation == model.simulation
        return Button { model.simulation = simulation } label: {
            Text(text).font(.system(size:12,weight:.semibold))
                .frame(width:52,height:24).foregroundStyle(on ? .white : Color(0xAEBBCA))
                .background(on ? Color(0x44556B) : .clear,in:RoundedRectangle(cornerRadius:7,style:.continuous))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
    private func toggle(_ o:Origin) {
        if model.simulated.contains(o) { model.simulated.remove(o) }
        else { model.simulated.insert(o) }
    }
}
