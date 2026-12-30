import SwiftUI
import ServiceManagement
import SignalCore
import MacSignals

struct SectionHeader:View {
    var icon:String
    var text:String
    var body: some View {
        HStack(spacing:9) {
            Image(systemName:icon).font(.system(size:14,weight:.semibold)).foregroundStyle(Color.action).frame(width:19)
            Text(text).font(.system(size:15,weight:.semibold))
            Spacer()
        }.frame(height:44)
    }
}
struct OptionLabel:View {
    var title:String
    var note:String
    var body:some View {
        VStack(alignment:.leading,spacing:4) {
            Text(title).font(.system(size:13,weight:.medium))
            Text(note).font(.system(size:12)).foregroundStyle(Color.mutedInk).fixedSize(horizontal:false,vertical:true)
        }
    }
}
struct Preferences:View {
    @ObservedObject var model:ShowModel
    var body:some View {
        VStack(spacing:14) {
            GroupBoxSurface(inset:22) {
                SectionHeader(icon:"sun.max",text:"键盘灯光")
                Divider()
                HStack(spacing:20) {
                    OptionLabel(title:"键盘闪烁色",note:"更改灯色或亮度会保存模式设置")
                    Spacer()
                    ColorEditor(rgb:$model.draft.base,title:"键盘闪烁和常亮共用色")
                    Divider().frame(height:32).padding(.horizontal,6)
                    Text("亮度").fontWeight(.medium)
                    Picker("亮度",selection:$model.draft.brightness) {
                        ForEach(1...4,id:\.self) { value in Text(String(value)).tag(value) }
                    }.labelsHidden().pickerStyle(.segmented).frame(width:156)
                    Button("恢复纯白") { model.draft.base = .white }.buttonStyle(ActionStyle())
                }.frame(height:62).disabled(model.locked)
                Divider().opacity(0.65)
                HStack {
                    OptionLabel(title:"右上九键待机",note:model.draft.darkStandby ?
                        "待机熄灭，有提醒时从每列下方亮起。闪烁只发送临时信号。" :
                        "待机常亮，有提醒时从每列上方变暗。四个方向灯保持常亮。")
                    Spacer()
                    Picker("右上九键待机",selection:$model.draft.idleDark) {
                        Text("熄灭").tag(true)
                        Text("常亮").tag(false)
                    }.labelsHidden().pickerStyle(.segmented).frame(width:234)
                }.frame(height:66).disabled(model.locked)
                Divider().opacity(0.65)
                HStack(spacing:14) {
                    Text("每列键数").fontWeight(.medium)
                    Picker("每列键数",selection:$model.draft.keyCount) {
                        ForEach(1...3,id:\.self) { n in Text("\(n) 键").tag(n) }
                    }.labelsHidden().pickerStyle(.segmented).frame(width:210)
                    Spacer()
                    Text("闪烁节奏").fontWeight(.medium)
                    Picker("闪烁节奏",selection:$model.draft.tempo) {
                        ForEach(Tempo.allCases,id:\.self) { t in Text(t.title).tag(t) }
                    }.labelsHidden().pickerStyle(.segmented).frame(width:234)
                }.frame(height:52).disabled(model.locked)
                Divider().opacity(0.65)
                ArrowOptions(model:model)
            }
            GroupBoxSurface(inset:22) {
                SectionHeader(icon:"power",text:"启动与连接")
                Divider()
                HStack {
                    OptionLabel(title:"登录时打开",note:"联动开启后，下次打开应用自动连接。手动关闭联动后只预览。")
                    Spacer()
                    if model.pendingLogin {
                        Button("在系统设置中允许") { SMAppService.openSystemSettingsLoginItems() }.buttonStyle(ActionStyle())
                    }
                    Toggle("登录时打开",isOn:Binding(get:{model.login || model.pendingLogin},set:{model.changeLogin($0)}))
                        .labelsHidden().toggleStyle(.switch).controlSize(.small)
                }.frame(height:58)
            }
            GroupBoxSurface(inset:22) {
                SectionHeader(icon:"hand.raised",text:"检测范围与权限")
                Divider()
                HStack {
                    OptionLabel(title:"飞书和微信",note:"只需授权程序坞（Dock）。在各应用中开启数字角标，未显示的消息不会触发。")
                    Spacer()
                    Button("程序坞访问权限") { model.privacy() }.buttonStyle(ActionStyle())
                }.frame(height:62)
                Divider().opacity(0.65)
                HStack {
                    OptionLabel(title:"Codex 结构化提问",note:"只读查询本机 Codex 会话状态、提问和回复标记。普通文本问句与审批不触发。")
                    Spacer()
                    Text("审批暂未接入").foregroundStyle(Color.mutedInk).font(.system(size:12))
                }.frame(height:62)
            }
            Spacer(minLength:0)
        }
    }

}

struct Diagnostics:View {
    @ObservedObject var model:ShowModel
    var body:some View {
        VStack(spacing:14) {
            GroupBoxSurface(inset:22) {
                SectionHeader(icon:"keyboard",text:"有线键盘")
                Divider()
                HStack(spacing:18) {
                    Image(systemName:"keyboard.fill").font(.system(size:31)).foregroundStyle(Color.action)
                        .frame(width:72,height:56).background(Color.action.opacity(0.06),in:RoundedRectangle(cornerRadius:10))
                    OptionLabel(title:model.deviceTitle,note:deviceNote)
                    Spacer()
                    if model.hardwareError == .permission {
                        Button("输入监控设置") {model.privacy(true)}.buttonStyle(ActionStyle())
                    }
                    if model.phase == .recovery {
                        Button("核对并恢复") {model.requestStop()}.buttonStyle(ActionStyle(primary:true))
                            .disabled(model.action != nil || model.secure || model.session == nil)
                    } else {
                        Button(model.action == .check ? "核对中…" : "只读自检") { model.checkDevice() }.buttonStyle(ActionStyle())
                            .disabled(model.action != nil || model.secure)
                    }
                }.frame(height:90)
            }
            GroupBoxSurface(inset:22) {
                HStack {
                    SectionHeader(icon:"waveform.path.ecg",text:"来源检测")
                    Button("立即检查") { model.refresh() }.buttonStyle(.link)
                }
                Divider()
                ForEach(Origin.allCases) { origin in
                    let sensor = model.readings.sources[origin]
                    HStack(spacing:10) {
                        SourceIcon(origin:origin)
                        Text(origin.name).fontWeight(.medium).frame(width:95,alignment:.leading)
                        Text(sensor?.reading.label(origin) ?? "检查中").frame(width:160,alignment:.leading)
                        Text(sensor?.lastSuccess.map { "最近成功  " + ShowModel.time($0) } ?? "暂无成功记录")
                            .foregroundStyle(Color.mutedInk).monospacedDigit()
                        Spacer()
                        if sensor?.reading == .unknown(.permission) {
                            Button("去授权") { model.privacy() }.buttonStyle(.link)
                        } else {
                            Text(origin == .codex ? "本机结构化提问" : "程序坞数字角标")
                                .foregroundStyle(Color.mutedInk).font(.system(size:12))
                        }
                    }.frame(height:52)
                    if origin != .wechat { Divider().opacity(0.65) }
                }
            }
            GroupBoxSurface(inset:22) {
                SectionHeader(icon:"externaldrive",text:"联动与恢复")
                Divider()
                HStack {
                    OptionLabel(title:usage,note:previous)
                    Spacer()
                    Button("导出诊断…") {model.export()}.buttonStyle(ActionStyle())
                }.frame(height:65)
                Divider().opacity(0.65)
                HStack(alignment:.top,spacing:10) {
                    Image(systemName:"info.circle").foregroundStyle(Color.action)
                    Text("提醒和方向灯只用临时信号，无需音频权限。开关联动、调整颜色或亮度会保存模式。关闭联动恢复冰蓝，只有修复旧版遗留记录才可能还原原灯图。")
                        .foregroundStyle(Color.mutedInk).font(.system(size:12)).lineSpacing(4).fixedSize(horizontal:false,vertical:true)
                }.padding(.vertical,14)
            }
            HStack {
                Text("Keyboard Show  \(AppVersion.display)").font(.system(size:11,weight:.medium,design:.rounded))
                Spacer()
                Text("仅在本机运行  ·  不导出聊天内容或按键记录").font(.system(size:11))
            }.padding(.horizontal,4).foregroundStyle(Color.mutedInk)
            Spacer(minLength:0)
        }
    }
    var usage:String {
        if let s = model.session { return "已发送临时列信号 \(model.pulseCount) 组  ·  灯图保存 \(s.pictures) 次  ·  模式设置 \(s.modes) 次" }
        if model.lastReceipt != nil { return "已恢复冰蓝和原灯图" }
        return "当前只预览灯光，未接管灯光接口"
    }
    var previous:String {
        if let s = model.session { return "连接于 \(ShowModel.time(s.started))，关闭设置窗口后仍在菜单栏运行。" }
        if let r = model.lastReceipt { return "最近一次恢复于 \(ShowModel.time(r.finish))，含恢复共发起灯图 \(r.pictures) 次、模式 \(r.modes) 次。" }
        return "接管前会核对冰蓝参数、原灯图和 USB 接口。"
    }
    var deviceNote:String {
        if model.phase == .recovery { return "请接回原 USB 接口。若灯光已手动更改，软件不会强行覆盖。" }
        if let d = model.lastVerified, model.verified { return "最近核对  " + ShowModel.time(d) + "  ·  已读回模式和 384 字节灯图" }
        if model.hardwareError == .permission { return "仅当键盘自检被拒绝时，才需核对输入监控权限。" }
        return "只接受当前型号与固件。自检不会改灯或修改键位。"
    }
}
