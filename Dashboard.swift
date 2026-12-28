import SwiftUI
import AppKit

private extension Color {
    init(_ rgb:Int){self.init(red:Double(rgb >> 16)/255,green:Double(rgb >> 8 & 255)/255,blue:Double(rgb & 255)/255)}
    static let ink=Color(0x192033), muted=Color(0x687287), indigoInk=Color(0x4758EA), edge=Color(0xDFE4EF)
}
struct AccountRow:Identifiable {
    let fast:Bool, id:String, name:String, nickname:String, shared:Bool, active:Bool, reading:Reading?,note:String?
}
final class DashboardState:ObservableObject {
    @Published var rows=[AccountRow]()
    @Published var busy=false; @Published var refreshing=false; @Published var cancelling=false
    @Published var message=""; @Published var detail=""
    @Published var caution=false
    @Published var scrollID:String?
    @Published var hasHidden=false
}
private struct ActionStyle:ButtonStyle {
    var fill:Color = .clear
    var border:Color = .clear
    var tint:Color = .ink
    var radius:CGFloat = 10
    @Environment(\.isEnabled) var enabled
    func makeBody(configuration:Configuration)->some View {
        configuration.label.foregroundStyle(tint)
            .contentShape(Rectangle())
            .background(RoundedRectangle(cornerRadius:radius).fill(fill))
            .overlay(RoundedRectangle(cornerRadius:radius).stroke(border,lineWidth:1))
            .opacity(enabled ? (configuration.isPressed ? 0.62:1) : 0.46)
    }
}
private struct Usage:View {
    let meter:Meter?
    let missing:String
    var body:some View {
        let value=meter?.percent ?? 0
        let shade=Color(value<20 ? 0xE9852F:value>75 ? 0x12A98F:0x5266F2)
        VStack(alignment:.leading,spacing:8) {
            Text(meter == nil ? "—":"\(value)%").font(.system(size:20,weight:.semibold)).monospacedDigit().foregroundStyle(meter != nil && value<20 ? Color(0xBF6013):.ink)
            GeometryReader { geo in
                Capsule().fill(Color(0xE2E7F2)).overlay(alignment:.leading) {
                    Capsule().fill(shade).frame(width:geo.size.width * CGFloat(value)/100)
                }
            }.frame(height:7)
            Text(meter?.caption(at:Date()) ?? missing).font(.system(size:12.5)).foregroundStyle(Color.muted).lineLimit(1).minimumScaleFactor(0.8)
        }.accessibilityElement(children:.combine)
    }
}
private struct Avatar:View {
    let row:AccountRow
    var body:some View {
        let colors=[(0x6578FA,0x4446D7,0xFFFFFF),(0xD5F5EF,0xACE8DC,0x126F65),(0xFEE4CF,0xFFCCA3,0x9D501A),(0xE7DEFF,0xDCCEFF,0x744BB0),(0xD3E9FF,0xB3D8FF,0x235BB3)]
        let idx=row.id=="A" ? 0:row.id=="B" ? 1:2+row.id.utf8.reduce(0){($0+Int($1))%3}
        let c=colors[idx]
        Text(String(row.name.prefix(1)).uppercased()).font(.system(size:22,weight:.semibold)).foregroundStyle(Color(c.2)).frame(width:47,height:47)
            .background(Circle().fill(LinearGradient(colors:[Color(c.0),Color(c.1)],startPoint:.topLeading,endPoint:.bottomTrailing))).accessibilityHidden(true)
    }
}
struct Dashboard:View {
    @ObservedObject var state:DashboardState
    unowned let helper:Helper
    private var title:some View {
        HStack(spacing:9){
            Image(nsImage:NSApp.applicationIconImage).resizable().frame(width:31,height:31)
            Text("Codex 多账号助手  "+(Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "")).font(.system(size:16,weight:.semibold))
        }.frame(maxWidth:.infinity).frame(height:54).background(Color(0xFDFDFF))
            .overlay(alignment:.bottom){Color.edge.frame(height:1)}
    }
    private var heading:some View {
        HStack(spacing:12) {
            Text("账号管理").font(.system(size:26,weight:.bold))
            Text("\(state.rows.count)").font(.system(size:14,weight:.semibold)).foregroundStyle(Color.muted).padding(.horizontal,10).frame(height:25).background(Color(0xE9ECF6),in:RoundedRectangle(cornerRadius:9))
            Spacer()
            Button {helper.quota()} label:{
                Label(state.refreshing ? "停止刷新":"刷新全部额度",systemImage:state.refreshing ? "stop.circle":"arrow.clockwise")
                    .frame(width:151,height:38)
            }.buttonStyle(ActionStyle(fill:.white,border:.edge,tint:Color(0x323C52))).disabled(state.busy && (!state.refreshing || state.cancelling))
            Button {helper.newAccount()} label:{Label("添加账号",systemImage:"plus").frame(width:127,height:38)}
                .buttonStyle(ActionStyle(fill:.indigoInk,tint:.white)).disabled(state.busy)
        }.font(.system(size:15,weight:.medium)).padding(.horizontal,32).frame(height:90)
    }
    private func card(_ r:AccountRow,_ w:CGFloat,_ bar:CGFloat)->some View {
        let first=w-224-2*bar
        let hint=r.note ?? (r.reading==nil ? "尚未查询额度":"暂无该时段数据")
        return HStack(spacing:0) {
            HStack(spacing:15){
                Avatar(row:r)
                VStack(alignment:.leading,spacing:9){
                    Text(verbatim:r.name).font(.system(size:16,weight:.semibold)).lineLimit(1).truncationMode(.middle).help(r.name+" · "+r.nickname)
                    HStack(spacing:8){
                        if r.active {
                            HStack(spacing:5){
                                Circle().fill(Color.indigoInk).frame(width:6,height:6)
                                Text("已打开")
                            }.font(.system(size:12,weight:.semibold)).foregroundStyle(Color.indigoInk).padding(.horizontal,8).frame(height:23).background(Color(0xDDE4FF),in:RoundedRectangle(cornerRadius:7))
                        }
                        if let note=r.note {
                            Text(note+(r.reading != nil && note != "查询中…" ? " · 上次读数":"")).foregroundStyle(Color(0xB96219))
                        }
                        else {HStack(spacing:4){
                            Image(systemName:r.shared ? "link":"lock")
                            Text(r.fast ? "快切窗口 · 独立历史":r.shared ? "共享历史和项目":prefs.bool(forKey:"sync."+r.id) ? "独立环境 · 自动同步":"独立环境")
                        }.foregroundStyle(Color.muted)}
                    }.font(.system(size:12.5)).lineLimit(1).minimumScaleFactor(0.8)
                }
            }.padding(.leading,22).padding(.trailing,12).frame(width:first,alignment:.leading)
            Usage(meter:r.reading?.short,missing:hint).frame(width:bar).help(r.reading?.raw ?? hint)
            Spacer().frame(width:45)
            Usage(meter:r.reading?.week,missing:hint).frame(width:bar).help(r.reading?.raw ?? hint)
            Spacer().frame(width:33)
            Button {helper.switchWindow(r.id)} label:{Text(r.fast ? "快切到窗口":r.active ? "返回窗口":"切换账号").font(.system(size:14,weight:.medium)).frame(width:91,height:37)}
                .buttonStyle(ActionStyle(fill:r.active ? Color(0xDEE5FF):.white,border:r.active ? .clear:Color.edge,tint:r.active ? Color(0x3F50CA):Color(0x34405D)))
            Menu {
                Button("仅切换，不同步"){helper.switchWindow(r.id,sync:false)}
                if r.active && r.fast {
                    Button("切到普通窗口"){helper.switchWindow(r.id,fast:false)}
                    Button("切到快切窗口"){helper.switchWindow(r.id,fast:true)}
                } else if !r.active {
                    Button(r.fast ? "切到快切窗口":"双窗口快切（实验）…"){helper.fastSwitch(r.id)}
                    Button("打开普通窗口"){helper.switchWindow(r.id,fast:false)}
                    Button("退出并重启切换…"){helper.launch(r.id)}.disabled(state.busy)
                    Divider()
                }
                Group {
                    Button("修改昵称…"){helper.selectedID=r.id;helper.rename()}
                    Button("上移"){helper.selectedID=r.id;helper.up()}.disabled(r.id==state.rows.first?.id)
                    Button("下移"){helper.selectedID=r.id;helper.down()}.disabled(r.id==state.rows.last?.id)
                    Divider()
                    if (r.shared || Profile.visible.first(where:{$0.id==r.id})?.hasLegacyLinks==true) && r.id != "A" {Button("断开共享…"){helper.selectedID=r.id;helper.detach()}.disabled(r.active)}
                    if !r.shared && r.id != "A" {
                        Button(prefs.bool(forKey:"sync."+r.id) ? "关闭与主账号同步":"启用与主账号同步…"){helper.configureSync(r.id)}
                    }
                    Button("移除账号…"){helper.selectedID=r.id;helper.remove()}.disabled(r.active || r.id=="A")
                }.disabled(state.busy)
            } label:{Image(systemName:"ellipsis").font(.system(size:16,weight:.semibold)).frame(width:38,height:34).contentShape(Rectangle())}
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().foregroundStyle(Color.muted).padding(.leading,5).help("账号操作")
            Spacer(minLength:0)
        }.frame(width:w,height:103).background(r.active ? Color(0xEFF2FF):.white,in:RoundedRectangle(cornerRadius:16))
            .overlay(RoundedRectangle(cornerRadius:16).strokeBorder(r.active ? Color(0xA6B2FB):Color.edge))
    }
    private var footer:some View {
        HStack(spacing:18){
            Button {helper.manualSync()} label:{Label("同步",systemImage:"arrow.triangle.2.circlepath")}.buttonStyle(.plain).help("手动同步项目和会话")
            Button {helper.history()} label:{Label("历史与续聊",systemImage:"clock.arrow.circlepath")}.buttonStyle(.plain)
            Menu {
                Button("立即备份…"){helper.backup()}
                Button("查看备份文件夹"){helper.folder()}
            } label:{Label("历史备份",systemImage:"externaldrive")}.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            Button {helper.note()} label:{Label("交接笔记",systemImage:"square.and.pencil")}.buttonStyle(.plain)
            Spacer(minLength:6)
            HStack(spacing:7){
                if state.busy {ProgressView().controlSize(.small)}
                else {Image(systemName:state.caution ? "exclamationmark.circle.fill":"checkmark.circle.fill").foregroundStyle(Color(state.caution ? 0xDA7B24:0x10A68F))}
                Text(state.message).lineLimit(1).truncationMode(.tail).foregroundStyle(Color.muted)
            }.font(.system(size:13)).help(state.detail)
            Divider().frame(height:19)
            Menu {
                Button("恢复已移除的账号"){helper.restore()}.disabled(!state.hasHidden)
                Button("复制交接笔记"){helper.copyNote()}
                Button("查看备份文件夹"){helper.folder()}
                Button("使用说明"){helper.help()}
                Divider()
                Button("退出助手"){helper.quit()}
            } label:{Image(systemName:"gearshape").font(.system(size:17)).frame(width:23,height:30)}.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("设置与说明").help("设置与说明")
        }.font(.system(size:14,weight:.medium)).foregroundStyle(Color(0x4D5871)).padding(.horizontal,32).frame(height:63)
            .background(.white).overlay(alignment:.top){Color.edge.frame(height:1)}.disabled(state.busy)
    }
    var body:some View {
        GeometryReader { geo in
            let w=geo.size.width-64
            let bar=min(225,max(132,164+(w-904)*0.24))
            VStack(spacing:0) {
                title
                heading
                HStack(spacing:0) {
                    Text("账号").padding(.leading,22).frame(width:w-224-2*bar,alignment:.leading)
                    Text("5 小时剩余").frame(width:bar+45,alignment:.leading)
                    Text("每周剩余")
                    Spacer()
                }.font(.system(size:14,weight:.medium)).foregroundStyle(Color.muted).padding(.horizontal,32).frame(height:38)
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing:11){
                            ForEach(state.rows){r in card(r,w,bar).id(r.id)}
                        }.padding(.bottom,14).frame(maxWidth:.infinity)
                    }.onChange(of:state.scrollID){id in if let id {proxy.scrollTo(id);state.scrollID=nil}}
                }
                footer
            }.frame(width:geo.size.width,height:geo.size.height).foregroundStyle(Color.ink).background(Color(0xF7F8FC))
        }.ignoresSafeArea().preferredColorScheme(.light)
    }
}
