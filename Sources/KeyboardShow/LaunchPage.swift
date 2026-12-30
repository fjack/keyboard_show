import SwiftUI
import AppKit
import SignalCore

private struct KeyCap: View {
    let label:String
    let lit:Bool
    var body:some View {
        Text(label).font(.system(size:15,weight:.semibold,design:.rounded))
            .foregroundStyle(lit ? Color(0x103B32) : .white)
            .frame(width:77,height:48)
            .background(LinearGradient(colors:lit ? [Color(0xD0FFEE),Color(0x57E3B6)] :
                                              [Color(0x435266),Color(0x2D3849)],startPoint:.topLeading,endPoint:.bottomTrailing),
                        in:RoundedRectangle(cornerRadius:9,style:.continuous))
            .overlay(RoundedRectangle(cornerRadius:9).stroke(lit ? Color(0x9BFFDE) : Color(0x738096),lineWidth:1))
            .background(RoundedRectangle(cornerRadius:9).fill(lit ? Color(0x349B7E) : Color(0x101925)).offset(y:4))
            .shadow(color:lit ? Color(0x37DFAB).opacity(0.55) : .black.opacity(0.24),radius:lit ? 10 : 4,y:3)
    }
}

private struct LaunchIcon:View {
    let app:LaunchApp?
    var body:some View {
        Group {
            if let app,let path = ShortcutController.url(app) {
                Image(nsImage:NSWorkspace.shared.icon(forFile:path.path)).resizable().interpolation(.high)
            } else {
                Image(systemName:app == nil ? "minus.circle" : "app.dashed")
                    .resizable().padding(6).foregroundStyle(Color(0x98A9BD))
            }
        }.frame(width:40,height:40)
    }
}

struct LaunchPage: View {
    @ObservedObject var model:ShowModel
    @ObservedObject var launcher:ShortcutController
    private var prefs:LaunchPreferences { launcher.preferences }
    private func destination(_ key:LaunchKey) -> LaunchApp? {
        prefs[key].application(for:key,lights:model.config)
    }
    private func subtitle(_ key:LaunchKey) -> String {
        if prefs[key] == .none {return "保留原有功能"}
        if launcher.testing {return launcher.detected.contains(key) ? "已识别" : "等待按下"}
        if !prefs.enabled {return "尚未启用"}
        return prefs[key] == .follow ? "跟随"+key.column : "固定应用"
    }
    var body:some View {
        VStack(spacing:14) {
            VStack(spacing:0) {
                HStack(spacing:10){
                    Image(systemName:"keyboard").font(.system(size:17)).foregroundStyle(Color(0xC1D2E5))
                    Text("按键启动").font(.system(size:17,weight:.bold))
                    Text("MK870   /   USB").font(.system(size:12,weight:.medium,design:.rounded)).foregroundStyle(Color(0x9FB2CB))
                    Spacer()
                    Text(prefs.enabled ? (model.secure ? "安全输入中" : "已开启") : "已关闭").font(.system(size:13,weight:.medium))
                    Toggle("启用按键启动",isOn:Binding(get:{prefs.enabled},set:{ value in
                        var next=prefs; next.enabled=value;launcher.save(next)
                    })).toggleStyle(.switch).labelsHidden().tint(Color.action)
                }.foregroundStyle(.white).frame(height:62)
                Divider().overlay(.white.opacity(0.12))
                HStack(spacing:0) {
                    ForEach(LaunchKey.allCases) { key in
                        if key != .printScreen { Divider().overlay(.white.opacity(0.15)).frame(height:58) }
                        let app=destination(key)
                        HStack(spacing:14) {
                            KeyCap(label:key.label,lit:launcher.detected.contains(key))
                            Image(systemName:"arrow.right").font(.system(size:14,weight:.medium)).foregroundStyle(Color(0x8499B4))
                            HStack(spacing:8){
                                LaunchIcon(app:app)
                                VStack(alignment:.leading,spacing:4) {
                                    Text(app?.name ?? "未绑定").font(.system(size:14,weight:.semibold)).foregroundStyle(.white)
                                    Text(subtitle(key)).font(.system(size:11.5,weight:.medium)).foregroundStyle(launcher.detected.contains(key) ? Color(0x69EFBD) : Color(0xAFBFD4))
                                }.frame(width:61,alignment:.leading)
                            }
                        }.frame(maxWidth:.infinity)
                    }
                }.frame(height:111)
                HStack(spacing:8){
                    let ok = launcher.ready && model.secure == false
                    Circle().fill(!launcher.issue.isEmpty ? Color(0xFFB571) : (ok ? Color(0x54DDB4) : Color(0x8197AE))).frame(width:7,height:7)
                    Text(launcher.testing ? "检测中，依次按下已绑定的键。此时不会打开任何应用。" : launcher.status)
                        .foregroundStyle(Color(0xD0DDEC)).font(.system(size:12))
                    Spacer()
                    if launcher.needsRetry {
                        Button("重新检查"){launcher.retry()}.buttonStyle(.plain).foregroundStyle(.white)
                            .disabled(model.secure)
                    }
                }.padding(.horizontal,16).frame(height:39).background(.black.opacity(0.2),in:RoundedRectangle(cornerRadius:9))
            }.padding(.horizontal,23).padding(.bottom,19)
                .background(LinearGradient(colors:[Color(0x202D40),Color(0x101925)],startPoint:.topLeading,endPoint:.bottomTrailing),
                            in:RoundedRectangle(cornerRadius:19,style:.continuous))
            GroupBoxSurface(inset:22) {
                HStack(spacing:0){
                    Text("物理按键").frame(width:149,alignment:.leading)
                    Text("启动应用").frame(width:283,alignment:.leading)
                    Text("原按键功能")
                    Spacer()
                    Text("试打开").frame(width:68)
                }.font(.system(size:12,weight:.medium)).foregroundStyle(Color.mutedInk).frame(height:40)
                ForEach(LaunchKey.allCases) {key in
                    Divider().opacity(0.7)
                    row(key)
                }
            }
            HStack(alignment:.top,spacing:11) {
                Image(systemName:"info.circle").font(.system(size:14)).padding(.top,1).foregroundStyle(Color.mutedInk)
                VStack(alignment:.leading,spacing:6) {
                    Text("选「跟随提醒列」时，应用随灯光列换位。选固定应用后，移动灯光列不影响启动键。")
                    Text("只响应这把 MK870 的三个单键。关闭按键启动或正常退出后，ScrLk 和 Pause 恢复原有功能。")
                }.font(.system(size:12.5)).foregroundStyle(Color.mutedInk)
                Spacer()
                if !launcher.issue.isEmpty {
                    Button("输入监控"){model.privacy(true)}.buttonStyle(ActionStyle())
                }
            }.padding(.vertical,4).padding(.horizontal,8)
            Spacer(minLength:0)
        }.onAppear{launcher.refreshApps()}.onDisappear {launcher.endTest(); launcher.focused=nil}
    }
    private func row(_ key:LaunchKey) -> some View {
        let app=destination(key)
        let available=app.map {launcher.installed.contains($0)} ?? false
        let enabled=prefs.enabled && launcher.ready && app != nil
        return HStack(spacing:0){
            HStack(spacing:10) {
                Text(key.label).font(.system(size:13,weight:.semibold,design:.rounded))
                    .frame(width:68,height:29)
                    .background(Color.page,in:RoundedRectangle(cornerRadius:7))
                    .overlay(RoundedRectangle(cornerRadius:7).stroke(Color.stroke))
                Text(key.column).font(.system(size:12)).foregroundStyle(Color.mutedInk)
            }.frame(width:149,alignment:.leading)
            Picker("设置 "+key.label+" 启动应用",selection:Binding(get:{prefs[key]},set:{ choice in
                var next=prefs; next[key]=choice; launcher.save(next)
            })) {
                ForEach(LaunchChoice.allCases) { choice in
                    let target=choice.application(for:key,lights:model.config)
                    let found=target.map{launcher.installed.contains($0)} ?? true
                    let title=choice == .follow ? "跟随提醒列 · "+(target?.name ?? "未分配") : (target?.name ?? "不绑定")
                    Text(title+(found ? "" : "（未安装）")).tag(choice).disabled(!found && choice != .follow)
                }
            }.pickerStyle(.menu).labelsHidden().frame(width:231,alignment:.leading).frame(width:283,alignment:.leading).disabled(launcher.testing)
            Text(app != nil && !available ? "未找到应用" : (enabled ? (key == .printScreen ? "同时保留原功能" : "接管亮度快捷键") : "保持原样"))
                .font(.system(size:13)).foregroundStyle(app != nil && !available ? Color.amber : Color.mutedInk)
            Spacer()
            Button("打开") { if let app {launcher.open(app)} }
                .accessibilityLabel("试打开"+(app?.name ?? key.label))
                .buttonStyle(ActionStyle()).frame(width:68).disabled(!available || launcher.testing || model.secure || model.snapshot)
        }.frame(height:66)
            .background(launcher.focused == key ? Color.action.opacity(0.065) : .clear,in:RoundedRectangle(cornerRadius:7))
    }
}

struct LaunchFooter:View {
    @ObservedObject var launcher:ShortcutController
    let blocked:Bool
    let dirtyLights:Bool
    var body:some View {
        HStack(spacing:10){
            Image(systemName:launcher.result.isEmpty ? "checkmark.circle" : "info.circle").foregroundStyle(Color.mutedInk)
            Text(launcher.result.isEmpty ?
                 (dirtyLights ? "启动设置自动保存。提醒灯页还有未应用的改动。" : "启动设置自动保存在这台 Mac 上，不会写入键盘灯图。") : launcher.result)
                .font(.system(size:12)).foregroundStyle(Color.mutedInk)
            Spacer()
            if !launcher.preferences.followsColumns {
                Button("恢复默认绑定"){
                    var value=LaunchPreferences();value.enabled=launcher.preferences.enabled;launcher.save(value)
                }.buttonStyle(ActionStyle()).disabled(launcher.testing)
            }
            Button(launcher.testing ? "结束检测":"检测按键"){
                if launcher.testing {launcher.endTest()} else {launcher.beginTest()}
            }.buttonStyle(ActionStyle(primary:true)).disabled(!launcher.ready || blocked || !launcher.preferences.hasBindings)
        }.frame(height:74)
    }
}
