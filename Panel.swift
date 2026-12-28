import AppKit
import SwiftUI
extension Helper {
    var selected:Profile? {Profile.visible.first{$0.id==selectedID}}
    var current:Profile? {
        let open=Profile.all.filter{instance($0.id) != nil}
        return open.first{$0.id==prefs.string(forKey:"lastWindow")} ?? open.first
    }
    func setup(){
        let w=NSWindow(contentRect:NSRect(x:0,y:0,width:968,height:Profile.visible.count<=2 ? 486:600),styleMask:[.titled,.closable,.miniaturizable,.resizable,.fullSizeContentView],backing:.buffered,defer:false)
        w.title="Codex 多账号助手"
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent=true
        w.titlebarSeparatorStyle = .none
        w.toolbar=NSToolbar(identifier:"AccountsToolbar")
        w.toolbarStyle = .unified
        w.toolbar?.showsBaselineSeparator=false
        w.appearance=NSAppearance(named:.aqua)
        w.minSize=NSSize(width:880,height:420)
        w.isReleasedWhenClosed=false
        panel=w
        let host=NSHostingView(rootView:Dashboard(state:dashboard,helper:self))
        host.sizingOptions=[]
        w.contentView=host
        w.center()
        update()
    }
    func refresh(_ id:String?){
        lastRefresh=nil;summary=nil
        selectedID=id
        update()
        dashboard.scrollID=id
    }
    func renderDashboard(){
        let rows=Profile.visible.map{ p in
            AccountRow(fast:fastInstance(p.id) != nil,id:p.id,name:p.displayName,nickname:p.nickname,shared:p.shared,active:instance(p.id) != nil,reading:Reading.cached(p.id),note:quotaID==p.id ? "查询中…" : quotaNotes[p.id])
        }
        dashboard.rows=rows
        dashboard.hasHidden=Profile.all.contains{$0.hidden}
        dashboard.busy=busy
        dashboard.refreshing=quotaID != nil
        dashboard.cancelling=cancelQuota
        let dates=rows.compactMap{$0.reading?.date}
        let stamp=DateFormatter()
        stamp.dateFormat="HH:mm"
        let count=rows.filter{$0.reading != nil && $0.note==nil}.count
        let last=dates.max().map{stamp.string(from:$0)} ?? ""
        let cached=dates.isEmpty ? "尚未刷新额度" : "已缓存 \(count)/\(rows.count)   ·   "+last
        let warning=clients.isEmpty || current != nil || fastProfile != nil ? nil:"未识别当前账号"
        dashboard.message=busy ? progress : warning ?? syncSummary ?? lastRefresh ?? cached
        dashboard.caution=warning != nil || syncWarning || rows.contains{$0.note != nil}
        dashboard.detail=busy ? progress : syncDetail ?? summary ?? "悬停在额度上查看完整的更新时间"
    }
    @objc func choose(_ sender:NSMenuItem){if let id=sender.representedObject as? String {switchWindow(id)}}
    @objc func onlySwitch(_ sender:NSMenuItem){if let id=sender.representedObject as? String {switchWindow(id,sync:false)}}
    func askName(_ value:String)->String? {
        let a=NSAlert()
        a.messageText=value.isEmpty ? "添加本地账号环境" : "修改备用昵称"
        a.informativeText=value.isEmpty ? "保存后将打开官方客户端，请在新环境中登录。默认不共享历史和项目。已有窗口会保留。" : "优先显示登录邮箱，再显示官方昵称，均不可用时显示此昵称。"
        let f=NSTextField(frame:NSRect(x:0,y:0,width:300,height:26))
        f.stringValue=value
        f.placeholderString="填写昵称"
        a.accessoryView=f
        a.window.initialFirstResponder=f
        a.addButton(withTitle:value.isEmpty ? "保存并登录" : "保存");a.addButton(withTitle:"取消")
        guard a.runModal() == .alertFirstButtonReturn else {return nil}
        let s=f.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
        guard (1...28).contains(s.count),!Profile.all.contains(where:{$0.nickname==s && s != value}) else {alert("请换一个名称","名称应为 1 至 28 个字符，且不能重复。");return nil}
        return s
    }
    @objc func newAccount(){
        guard let name=askName("") else {return}
        let p=Profile(id:UUID().uuidString,name:name)
        Profile.all.append(p)
        refresh(p.id)
        switchWindow(p.id)
    }
    @objc func rename(){
        guard let p=selected,let i=Profile.all.firstIndex(where:{$0.id==p.id}),let name=askName(p.nickname) else {return}
        Profile.all[i].name=name;refresh(p.id);update()
    }
    @objc func up(){move(-1)}
    @objc func down(){move(1)}
    func move(_ n:Int){
        guard let i=Profile.visible.firstIndex(where:{$0.id==selectedID}) else{return}
        var list=Profile.visible
        guard list.indices.contains(i),list.indices.contains(i+n) else {return}
        list.swapAt(i,i+n)
        Profile.all=list+Profile.all.filter{$0.hidden};refresh(list[i+n].id)
    }
    @objc func remove(){
        guard let p=selected,let i=Profile.all.firstIndex(where:{$0.id==p.id}) else {return}
        guard instance(p.id)==nil,fastInstance(p.id)==nil,p.id != "A" else {alert("无法移除","默认数据目录和正在运行的环境需要保留。");return}
        if alert("移除「"+p.displayName+"」？","只从列表隐藏，保留本地登录、共享关系和历史。可点恢复找回。","移除"){syncToken=UUID();syncSummary=nil;syncDetail=nil;syncWarning=false;Profile.all[i].hidden=true;refresh(current?.id)}
    }
    @objc func restore(){
        guard Profile.all.contains(where:{$0.hidden}) else {alert("没有已移除的账号","所有账号已显示。");return}
        Profile.all=Profile.all.map{var p=$0;p.hidden=false;return p};refresh(current?.id)
    }
    @objc func detach(){
        guard let p=selected,p.id != "A",p.shared || Library.hasLocalIndex(p.home) else {alert("请选择共享账号","主历史库和独立环境无需断开。");return}
        guard instance(p.id)==nil,fastInstance(p.id)==nil,clients.isEmpty || current != nil else {alert("请先切换到其他账号","目标环境仍在使用或无法识别。");return}
        let note=Library.hasLocalIndex(p.home) ? "共享索引已变成普通文件，无法直接切换。断开时会把该文件保存在 Backups 下的 Index 目录。断开后请再次点击切换账号。\n" : ""
        guard alert("断开「"+p.displayName+"」的共享？",note+"该账号将恢复加入前的独立索引。共享期间的对话保留在主库。已同步的项目目录记录仍会保留。确认该环境的 CLI 和插件均已关闭。","断开") else{return}
        syncToken=UUID();syncSummary=nil;syncDetail=nil;syncWarning=false
        do {try Library.disconnect(p.home);prefs.removeObject(forKey:"sync."+p.id);refresh(p.id)}catch{alert("无法断开",error.localizedDescription)}
    }
    @objc func folder(){
        do {try Library.mkdir(Library.backups);NSWorkspace.shared.open(Library.backups)}catch{alert("无法打开备份",error.localizedDescription)}
    }
    @objc func backup(){
        busy=true;progress="正在备份主历史库…";update()
        DispatchQueue.global(qos:.userInitiated).async {
            let result=Result{try Library.backup()}
            DispatchQueue.main.async {
                self.busy=false;self.update()
                switch result {case .success(let url):NSWorkspace.shared.activateFileViewerSelecting([url])
                case .failure(let e):self.alert("备份失败",e.localizedDescription)}
            }
        }
    }
    @objc func quota(){
        if quotaID != nil {
            cancelQuota=true
            progress="正在结束本次查询，后续账号将跳过…"
            update()
            return
        }
        let profiles=Profile.visible
        guard !busy,!profiles.isEmpty else{return}
        syncSummary=nil;syncDetail=nil;syncWarning=false
        busy=true
        cancelQuota=false
        summary=nil
        readNext(profiles,index:0,success:0,skipped:0,snapshot:nil)
    }

    private func readNext(_ profiles:[Profile],index:Int,success:Int,skipped:Int,snapshot:String?){
        guard index<profiles.count,!cancelQuota else {
            let stopped=cancelQuota
            quotaID=nil
            busy=false
            cancelQuota=false
            var parts=[stopped ? "已停止刷新" : "额度刷新完成","已更新 \(success)/\(profiles.count)"]
            if skipped>0 {parts.append("未登录 \(skipped)")}
            if index>success+skipped {parts.append("查询失败 \(index-success-skipped)")}
            if let snapshot {parts.append("本机会话快照（账号未核实） "+snapshot)}
            summary=parts.joined(separator:"  ·  ")
            let f=DateFormatter()
            f.dateFormat="HH:mm"
            lastRefresh=(stopped ? "已停止  ·  " : "")+"已更新 \(success)/\(profiles.count)   ·   "+f.string(from:Date())
            update()
            return
        }
        let p=profiles[index]
        quotaID=p.id
        progress="正在刷新额度  \(index+1)/\(profiles.count)  ·  "+p.displayName
        update()
        let launched=instance(p.id)?.launchDate
        DispatchQueue.global(qos:.userInitiated).async {
            let signedIn=fm.fileExists(atPath:p.home.appendingPathComponent("auth.json").path)
            let text=signedIn ? Quota.read(p.home) : nil
            let local=signedIn && text==nil ? launched.flatMap{Quota.recent(p.home,since:$0)} : nil
            DispatchQueue.main.async {
                if let text {
                    text.save(p.id)
                    self.quotaNotes[p.id]=nil
                } else {
                    self.quotaNotes[p.id]=signedIn ? "查询失败" : "未登录"
                }
                let recent=self.instance(p.id)?.launchDate==launched ? local : nil
                self.readNext(profiles,index:index+1,success:success+(text==nil ? 0 : 1),
                              skipped:skipped+(signedIn ? 0 : 1),snapshot:recent ?? snapshot)
            }
        }
    }
}
