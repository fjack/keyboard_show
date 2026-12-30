import SwiftUI
import AppKit
import SignalCore
import MacSignals

struct ActionStyle: ButtonStyle {
    var primary = false
    var danger = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration:ButtonStyleConfiguration) -> some View {
        let color: Color = danger ? Color(0xBF3B33) : .action
        return configuration.label
            .font(.system(size:13,weight:.medium))
            .padding(.horizontal,14)
            .frame(minHeight:32)
            .foregroundStyle(primary ? .white : (danger ? color : Color.ink))
            .background(primary ? color : .white,in:RoundedRectangle(cornerRadius:9,style:.continuous))
            .overlay(RoundedRectangle(cornerRadius:9,style:.continuous).stroke(primary ? .clear : Color.stroke))
            .opacity(enabled ? (configuration.isPressed ? 0.72 : 1) : 0.48)
    }
}
struct GroupBoxSurface<Content:View>: View {
    var inset:CGFloat = 18
    @ViewBuilder var content:Content
    var body: some View {
        VStack(spacing:0) { content }
            .padding(.horizontal,inset)
            .frame(maxWidth:.infinity)
            .background(Color.card,in:RoundedRectangle(cornerRadius:15,style:.continuous))
            .overlay(RoundedRectangle(cornerRadius:15,style:.continuous).stroke(Color.stroke,lineWidth:0.9))
    }
}
struct BadgeLabel:View {
    var text:String
    var color:Color
    var body:some View {
        HStack(spacing:6) {
            Circle().fill(color).frame(width:6,height:6)
            Text(text).font(.system(size:12,weight:.medium))
        }
        .padding(.horizontal,10).frame(height:24)
        .foregroundStyle(color)
        .background(color.opacity(0.085),in:Capsule())
    }
}
struct SourceIcon:View {
    var origin:Origin
    private static let icons:[Origin:NSImage] = {
        var table = [Origin:NSImage]()
        for o in Origin.allCases {
            if let path = NSWorkspace.shared.urlForApplication(withBundleIdentifier:o.bundleID) {
                table[o] = NSWorkspace.shared.icon(forFile:path.path)
            }
        }
        return table
    }()
    var body:some View {
        if let icon = Self.icons[origin] {
            Image(nsImage:icon).resizable().interpolation(.high).frame(width:32,height:32)
        } else {
            Image(systemName:origin == .codex ? "chevron.left.forwardslash.chevron.right" : "bubble.left.fill")
                .frame(width:32,height:32)
        }
    }
}
struct ColorEditor:View {
    @Binding var rgb:RGB
    var title = "键盘底色"
    @ViewState private var field:String = ""
    @FocusState private var editing:Bool
    var body:some View {
        HStack(spacing:10) {
            ColorPicker(title,selection:Binding(get:{ rgb.color },set:{ if let v = RGB($0) { rgb = v; field = v.hex } }),
                        supportsOpacity:false)
                .labelsHidden().frame(width:46).help("选择" + title)
            TextField("#RRGGBB",text:$field)
                .textFieldStyle(.plain).accessibilityLabel(title + " HEX")
                .font(.system(size:12,weight:.medium,design:.monospaced))
                .foregroundStyle(Color.ink)
                .frame(width:67).focused($editing)
                .onChange(of:field) { _,value in
                    if editing, let color = parsed(value), color != rgb { rgb = color }
                }
                .onSubmit { save(); editing = false }
                .onChange(of:editing) { _,focused in if !focused { save() } }
                .onAppear { field = rgb.hex }
                .onChange(of:rgb) { _,new in if !editing { field = new.hex } }
        }.frame(width:128,alignment:.leading)
    }
    private func parsed(_ s:String) -> RGB? {
        let normalized = s.trimmingCharacters(in:.whitespacesAndNewlines)
        let hex = normalized.hasPrefix("#") ? String(normalized.dropFirst()) : normalized
        guard hex.utf8.count == 6, hex.allSatisfy({$0.isHexDigit}), let value = UInt32(hex,radix:16) else { return nil }
        return RGB(value)
    }
    private func save() {
        if let value = parsed(field) { rgb = value }
        field = rgb.hex
    }
}
struct KeyMenu:View {
    @ObservedObject var model:ShowModel
    var origin:Origin
    @ViewState private var shown = false
    var current:Int { model.draft.rules[origin]!.position }
    var body:some View {
        Button { shown.toggle() } label: {
            HStack(spacing:8) {
                Text(model.draft.names(current)).font(.system(size:12,weight:.medium,design:.rounded)).fixedSize()
                Spacer()
                Image(systemName:"chevron.down").font(.system(size:9,weight:.bold)).foregroundStyle(Color.mutedInk)
            }.padding(.horizontal,10).frame(width:166,height:28)
                .background(Color(0xF5F7FA),in:RoundedRectangle(cornerRadius:7))
                .overlay(RoundedRectangle(cornerRadius:7).stroke(Color.stroke))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel("设置" + origin.name + "按键")
        .popover(isPresented:$shown,arrowEdge:.bottom) {
            VStack(alignment:.leading,spacing:4) {
                ForEach(KeyPosition.supported,id:\.self) { slot in
                    let other = model.draft.rules.first(where:{$0.value.position==slot})?.key
                    Button {
                        model.selected = origin
                        model.draft.move(origin,to:slot)
                        shown = false
                    } label: {
                        HStack {
                            Text(model.draft.names(slot)).font(.system(size:12,weight:.medium,design:.rounded)).fixedSize()
                            Spacer()
                            if slot == current { Image(systemName:"checkmark").foregroundStyle(Color.action) }
                            else { Text("与" + (other?.name ?? "") + "互换").foregroundStyle(Color.mutedInk) }
                        }.padding(.horizontal,9).frame(width:280,height:29)
                            .background(slot == current ? Color.action.opacity(0.07) : .clear,in:RoundedRectangle(cornerRadius:6))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }.padding(8)
        }
    }
}
struct RuleRow:View {
    @ObservedObject var model:ShowModel
    var origin:Origin
    var rule:Rule { model.draft.rules[origin]! }
    var status:Reading { model.readings.sources[origin]?.reading ?? .unknown(.unavailable) }
    var lightOnly: Bool { model.simulation }
    var dot:Color {
        switch status {
        case .active: return .good
        case .syncing: return .action
        case .unknown: return .amber
        default: return Color(0xABB7C5)
        }
    }
    var title:String {
        if model.config.rules[origin]?.enabled != rule.enabled { return rule.enabled ? "待启用" : "待关闭" }
        if origin == .codex && status == .clear { return "无待答提问" }
        if origin == .codex && status == .active { return "等待回答" }
        return status.label(origin)
    }
    // Indicate the light the rule would produce. The operation counters and
    // last confirmed keyboard drawing carry the actual transport information.
    var lightingLabel: String? {
        guard rule.enabled else { return nil }
        if status == .syncing { return "暂停闪烁" }
        guard status == .active || status == .clear else { return nil }
        if status == .clear { return model.draft.idleDark ? "待机熄灭" : "待机常亮" }
        return model.draft.base == .white ? "键盘闪白" : "闪烁 " + model.draft.base.hex
    }
    var body: some View {
        HStack(spacing:0) {
            Button {
                model.selected = origin
            } label: {
                HStack(spacing:10) {
                    SourceIcon(origin:origin)
                    VStack(alignment:.leading,spacing:2) {
                        Text(origin.name).font(.system(size:14,weight:.semibold))
                        Text(origin == .codex ? "结构化提问" : "程序坞角标").font(.system(size:11)).foregroundStyle(Color.mutedInk)
                    }
                    if !model.locked && model.selected == origin && !lightOnly {
                        Image(systemName:"scope").font(.system(size:12,weight:.medium)).foregroundStyle(Color.action)
                    }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
                .help("选中 \(origin.name)，再点击键盘右上角的任一提醒键")
                .frame(width:131,alignment:.leading)
            if lightOnly {
                Toggle(model.simulated.contains(origin) ? "模拟亮起" : "模拟熄灭",isOn:Binding(
                    get:{ model.simulated.contains(origin) },
                    set:{ if $0 { model.simulated.insert(origin) } else { model.simulated.remove(origin) } }
                )).toggleStyle(.checkbox).frame(width:110,alignment:.leading)
            } else {
                HStack(spacing:7) {
                    Circle().fill(dot).frame(width:7,height:7)
                    VStack(alignment:.leading,spacing:3) {
                        Text(title).font(.system(size:13,weight:status == .active ? .semibold : .regular))
                            .foregroundStyle(status == .active ? Color.ink : Color.mutedInk)
                        if let lightingLabel {
                            Text(lightingLabel).font(.system(size:11,weight:.medium))
                                .foregroundStyle(status == .active ? Color.action : Color.mutedInk)
                        }
                    }
                }.frame(width:110,alignment:.leading)
                    .help(status == .syncing ? "Codex 压缩上下文时收到了新输入。等待答复记录同步，若仍有待答提问将恢复闪烁。" :
                        model.readings.sources[origin]?.lastSuccess.map { "最近成功检查 " + ShowModel.time($0) } ?? "尚无成功记录")
            }
            KeyMenu(model:model,origin:origin).disabled(model.locked).frame(width:182,alignment:.leading)
            if let key = LaunchKey.allCases.first(where:{$0.position == rule.position}) {
                ShortcutLink(model:model,launcher:model.shortcuts,key:key)
            }
            Spacer(minLength:2)
            Toggle("启用 \(origin.name)",isOn:Binding(get:{rule.enabled},set:{ model.draft.rules[origin]?.enabled = $0 }))
                .toggleStyle(.switch).controlSize(.small).labelsHidden()
                .disabled(lightOnly || model.locked)
        }
        .frame(height:56)
    }
}
private struct ShortcutLink:View {
    @ObservedObject var model:ShowModel
    @ObservedObject var launcher:ShortcutController
    let key:LaunchKey
    var body:some View {
        let target = launcher.preferences.destination(key,lights:model.draft)
        Button {
            launcher.focused = key
            launcher.refreshApps()
            model.screen = .shortcuts
        } label:{
            HStack(spacing:6) {
                Text(key.label).font(.system(size:11,weight:.semibold,design:.rounded))
                    .frame(width:48,height:23).background(Color.page,in:RoundedRectangle(cornerRadius:5))
                    .overlay(RoundedRectangle(cornerRadius:5).stroke(Color.stroke))
                Text(target?.name ?? (launcher.preferences.enabled ? "未绑定" : "设置"))
                    .font(.system(size:12,weight:.medium)).foregroundStyle(Color.action)
                Image(systemName:"chevron.right").font(.system(size:9,weight:.semibold)).foregroundStyle(Color.mutedInk)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).frame(width:135,alignment:.leading).help("设置 " + key.label + " 的启动应用")
    }
}
private struct KeyboardColors: View {
    @ObservedObject var model: ShowModel
    var body: some View {
        VStack(alignment:.leading,spacing:0) {
            HStack(spacing:9) {
                Text("键盘闪烁色").font(.system(size:14,weight:.semibold))
                Spacer()
                Button("恢复纯白") { model.draft.base = .white }
                    .buttonStyle(.plain).foregroundStyle(Color.action)
                    .font(.system(size:12,weight:.medium)).help("把底色设为 #FFFFFF")
            }
            ColorEditor(rgb:$model.draft.base,title:"键盘闪烁和常亮共用色")
                .padding(.horizontal,9).frame(maxWidth:.infinity,minHeight:32,alignment:.leading)
                .background(Color.page,in:RoundedRectangle(cornerRadius:8)).padding(.top,9)
            Text("三列和其他常亮键共用此颜色")
                .font(.system(size:11.5)).foregroundStyle(Color.mutedInk).padding(.top,6)
            Divider().padding(.vertical,10)
            HStack(spacing:6) {
                Text("九键待机").font(.system(size:12,weight:.medium))
                Spacer()
                Picker("右上九键待机",selection:$model.draft.idleDark) {
                    Text("熄灭").tag(true)
                    Text("常亮").tag(false)
                }.pickerStyle(.segmented).labelsHidden().frame(width:121)
            }
            Text(model.draft.idleDark ? "同列有提醒时，方向灯随之亮起" : "九键常亮时，方向灯也保持常亮")
                .font(.system(size:11.5)).foregroundStyle(Color.mutedInk).padding(.top,9)
        }.frame(width:197,alignment:.leading).disabled(model.locked)
    }
}
struct Rules:View {
    @ObservedObject var model:ShowModel
    var body:some View {
        GroupBoxSurface(inset:22) {
            HStack(spacing:0) {
                VStack(spacing:0) {
                    HStack(spacing:0) {
                        Text("提醒来源").frame(width:131,alignment:.leading)
                        Text(model.simulation ? "模拟状态" : "状态与灯效").frame(width:110,alignment:.leading)
                        Text("提醒列 · 从上到下").frame(width:182,alignment:.leading)
                        Text("按键启动").frame(width:135,alignment:.leading)
                        Spacer()
                        Text("启用").frame(width:44)
                    }.font(.system(size:12,weight:.medium)).foregroundStyle(Color.mutedInk).frame(height:36)
                    ForEach(Origin.allCases) { o in
                        Divider().opacity(0.6)
                        RuleRow(model:model,origin:o)
                    }
                }
                Divider().padding(.horizontal,18).frame(height:171)
                KeyboardColors(model:model)
            }
        }
    }
}
