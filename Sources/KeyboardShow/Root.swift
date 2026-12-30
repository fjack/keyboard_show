import AppKit
import SwiftUI
import SignalCore
import MacSignals

/// Keep the accessible name as text. A missing optional macOS typeface
/// falls back to a readable italic without a network or font installation.
private struct Wordmark:View {
    private static let lettering:Font = {
        if let face = NSFont(name:"SnellRoundhand-Bold",size:27) {return Font(face)}
        if let fallback = NSFont(name:"Baskerville-SemiBoldItalic",size:23) {return Font(fallback)}
        return .system(size:22,weight:.semibold,design:.serif).italic()
    }()
    var body:some View {
        HStack(alignment:.firstTextBaseline,spacing:10) {
            Text("Keyboard Show").font(Self.lettering)
            Text("by xiaoxin").font(.system(size:13.5,weight:.medium,design:.serif).italic())
                .foregroundStyle(Color.mutedInk)
        }.lineLimit(1).fixedSize()
    }
}

struct AppView:View {
    static let size = NSSize(width:944,height:742)
    @ObservedObject var model:ShowModel
    var body:some View {
        VStack(spacing:0) {
            header
            Group {
                switch model.screen {
                case .lights:
                    VStack(spacing:14) {
                        KeyboardPreview(model:model)
                        Rules(model:model)
                    }
                case .shortcuts: LaunchPage(model:model,launcher:model.shortcuts)
                case .settings: Preferences(model:model)
                case .diagnostics: Diagnostics(model:model)
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.top)
            if model.screen == .shortcuts {
                LaunchFooter(launcher:model.shortcuts,blocked:model.secure || model.snapshot,dirtyLights:model.dirty)
            } else {footer}
        }
        .padding(.horizontal,24)
        .frame(width:Self.size.width,height:Self.size.height)
        .background(Color.page)
        .foregroundStyle(Color.ink)
        .tint(Color.action)
        .preferredColorScheme(.light)
        .environment(\.colorScheme,.light)
        .environment(\.locale,Locale(identifier:"zh_Hans_CN"))
        .alert("Keyboard Show",isPresented:Binding(get:{model.alertMessage != nil},set:{if !$0 { model.alertMessage = nil }})) {
            Button("好",role:.cancel) {}
        } message: { Text(model.alertMessage ?? "") }
    }
    var header:some View {
        HStack(spacing:12) {
            Wordmark()
            BadgeLabel(text:model.statusTitle,color:model.hardwareError != nil || model.phase == .recovery ? .amber : (model.phase == .running ? .good : .mutedInk))
            Spacer()
            HStack(spacing:2) {
                ForEach(Screen.allCases) { page in
                    let current = model.screen == page
                    Button {
                        model.screen = page
                        if page == .settings { model.refreshLogin() }
                        if page == .shortcuts { model.shortcuts.focused=nil;model.shortcuts.refreshApps() }
                        else {model.shortcuts.endTest()}
                    } label: {
                        Text(page.rawValue).font(.system(size:13,weight:current ? .semibold : .medium))
                            .frame(width:82,height:28)
                            .foregroundStyle(current ? Color.ink : Color.mutedInk)
                            .background(current ? Color.white : .clear,in:RoundedRectangle(cornerRadius:8,style:.continuous))
                            .shadow(color:.black.opacity(current ? 0.07 : 0),radius:2,y:1)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(current ? .isSelected : [])
                }
            }.padding(3).background(Color(0xE6EBF2),in:RoundedRectangle(cornerRadius:11,style:.continuous))
        }.frame(height:64).padding(.leading,66)
    }
    var footer:some View {
        HStack(spacing:10) {
            Image(systemName:footerIcon).foregroundStyle(model.hardwareError == nil ? Color.mutedInk : Color.amber)
            Text(footerText).foregroundStyle(Color.mutedInk).font(.system(size:12)).lineLimit(2)
                .help(model.phase == .running ? "计数是本次联动发起的保存命令，不代表芯片的实际擦写次数。临时闪烁信号另见设备自检。" : footerText)
            Spacer()
            if model.dirty {
                Button("放弃修改") { model.draft = model.config }.buttonStyle(ActionStyle())
                Button("应用设置") { model.save() }.buttonStyle(ActionStyle(primary:true))
                    .disabled(!model.draft.valid).keyboardShortcut("s",modifiers:.command)
            } else if model.waitingForLightAccess {
                Button("关闭键盘联动") { model.requestStop() }
                    .buttonStyle(ActionStyle()).disabled(model.action != nil)
            } else if model.phase == .running || model.phase == .recovery {
                if model.simulation {
                    Button("返回实时预览") { model.simulation = false }.buttonStyle(ActionStyle())
                } else if model.canTest || model.testing != nil {
                    Button(model.testing == nil ? "三列试灯" : "结束试灯") { model.toggleTest() }
                        .buttonStyle(ActionStyle()).help("只发临时灯光信号。左、中、右、全部各 8 秒，然后跟随真实提醒。")
                }
                if model.phase == .running {
                    Button("关闭键盘联动") { model.requestStop() }
                        .buttonStyle(ActionStyle()).disabled(model.stopping)
                } else if model.legacyPending && model.screen != .diagnostics {
                    Button("核对旧版记录") { model.screen = .diagnostics }.buttonStyle(ActionStyle())
                }
            } else {
                if !model.simulation {
                    if model.screen == .lights && model.config != Configuration() {
                        Button("恢复默认设置") { model.draft = Configuration() }.buttonStyle(ActionStyle())
                    }
                    if model.hardwareError != nil {
                        if model.screen == .diagnostics {
                            Button("返回提醒灯") { model.screen = .lights }.buttonStyle(ActionStyle())
                        } else {
                            Button("查看设备") { model.screen = .diagnostics }.buttonStyle(ActionStyle())
                        }
                    } else {
                        Button("开启键盘联动") { model.begin() }
                            .buttonStyle(ActionStyle(primary:true)).disabled(!model.canStart)
                    }
                } else {
                    Button("返回实时预览") { model.simulation = false }.buttonStyle(ActionStyle(primary:true))
                }
            }
        }.frame(height:74)
    }
    var footerIcon:String {
        if model.hardwareError != nil { return "exclamationmark.triangle" }
        if !model.notice.isEmpty { return "checkmark.circle" }
        if model.session != nil { return "keyboard" }
        return model.simulation ? "display" : "info.circle"
    }
    var footerText:String {
        if model.phase == .recovery { return model.shortInfo }
        if model.hardwareError == .secure {return model.shortInfo}
        if model.action == .apply {
            return "切换灯光时可能会暗约 2 秒，请保持键盘连接。"
        }
        if model.testing != nil { return model.shortInfo }
        if model.dirty {
            if !model.draft.valid {return "请为闪烁选择非黑色底色"}
            if model.draft.base != model.config.base || model.draft.brightness != model.config.brightness {
                return "更改共用灯色或亮度会保存一次模式设置。提醒闪烁不保存灯图。"
            }
            if model.draft.arrowMask != model.config.arrowMask {
                if !model.draft.idleDark {return "九键待机常亮时，下方四个方向灯也常亮。"}
                if model.draft.arrowMask == ArrowLight.allOn {return "四个方向灯将保持常亮，方向键功能不变。"}
                if !model.config.idleDark {return "关闭方向灯会同时让右上九键待机熄灭。提醒时同列方向灯跟随闪烁。"}
                return "方向灯按待机设置显示。提醒时同列方向灯会亮起，↑ 和 ↓ 共用中列。"
            }
            if model.draft.rules.mapValues(\.position) != model.config.rules.mapValues(\.position) {
                return "已预览键位互换。应用后，跟随提醒列的启动键会一起换位。"
            }
            if model.draft.idleDark != model.config.idleDark {
                return model.draft.idleDark ? "应用后，右上九键只在有提醒时亮起。" : "右上九键和方向灯将保持待机常亮。"
            }
            return "当前为设置预览，应用后生效"
        }
        if !model.notice.isEmpty { return model.notice }
        if model.simulation { return "模拟只影响屏幕。点右上角任意提醒键，切换整列效果。" }
        if model.session != nil { return model.shortInfo }
        if model.hardwareError != nil { return model.shortInfo }
        if model.config.enabled.isEmpty { return "请先启用至少一个提醒来源" }
        if model.screen == .lights { return "选择应用后点击右上角任意一列即可换位。切换到提醒模式时会保存一次设置。" }
        return model.shortInfo
    }
}
