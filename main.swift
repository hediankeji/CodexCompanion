import AppKit

let fm = FileManager.default
let root = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/CodexCompanion")
let bundle = "com.openai.codex"
var client:URL {
    let folders=[URL(fileURLWithPath:"/Applications"),fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications")]
    let candidates=folders.flatMap { dir in ["ChatGPT.app","Codex.app"].map{dir.appendingPathComponent($0)} }
    let running=NSRunningApplication.runningApplications(withBundleIdentifier:bundle).compactMap{$0.bundleURL}
    return (running+candidates).first{ app in
        candidates.contains(where:{$0.path==app.path}) && Bundle(url:app)?.bundleIdentifier==bundle
    } ?? candidates[0]
}
let prefs = UserDefaults.standard
func environment(_ base: URL,_ key:String="B") throws -> [String:String] {
    var env = [String:String]()
    for (key, name) in [("CODEX_HOME","Home-"+key),("CODEX_ELECTRON_USER_DATA_PATH","Desktop-"+key)] {
        let dir = base.appendingPathComponent(name)
        try fm.createDirectory(at: dir, withIntermediateDirectories:true, attributes:[.posixPermissions:0o700])
        guard dir.resolvingSymlinksInPath().path == dir.path else { throw CocoaError(.fileWriteNoPermission) }
        env[key] = dir.path
    }
    return env
}
func populated(_ env: [String:String]) -> Bool {
    env.count == 2 && env.values.allSatisfy { (try? fm.contentsOfDirectory(atPath:$0).isEmpty) == false }
}
func identity(_ p:NSRunningApplication) -> String {
    "\(p.processIdentifier)-\(p.launchDate?.timeIntervalSince1970 ?? 0)"
}
final class Helper:NSObject, NSApplicationDelegate, NSMenuDelegate {
    var bar:NSStatusItem!
    var panel:NSWindow?
    let dashboard=DashboardState()
    var selectedID:String?
    var lastRefresh:String?
    var summary:String?
    var progress = ""
    var shareRequested=false
    var quotaNotes=[String:String]()
    var quotaID:String?
    var cancelQuota=false

    func applicationShouldHandleReopen(_ sender:NSApplication, hasVisibleWindows flag:Bool)->Bool {
        showPanel()
        return true
    }
    @objc func showPanel(){
        if panel == nil {setup()}
        if bar != nil { update() }
        NSApp.activate(ignoringOtherApps:true)
        panel?.makeKeyAndOrderFront(nil)
    }
    var busy = false
    let menu = NSMenu()
    var clients:[NSRunningApplication] { NSRunningApplication.runningApplications(withBundleIdentifier:bundle).filter{ !$0.isTerminated } }
    func instance(_ label:String) -> NSRunningApplication? {
        clients.first { identity($0) == prefs.string(forKey:label) }
    }
    func applicationDidFinishLaunching(_ n:Notification) {
        let main = NSMenu()
        let item = main.addItem(withTitle:"助手",action:nil,keyEquivalent:"")
        let sub = NSMenu()
        item.submenu = sub
        sub.addItem(withTitle:"显示助手",action:#selector(showPanel),keyEquivalent:"0").target = self
        sub.addItem(withTitle:"关闭窗口",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        sub.addItem(withTitle:"退出助手",action:#selector(quit),keyEquivalent:"q").target = self
        let edit = main.addItem(withTitle:"编辑",action:nil,keyEquivalent:"")
        let edits = NSMenu(title:"编辑")
        edit.submenu = edits
        for (name,cmd,key) in [("剪切","cut:","x"),("复制","copy:","c"),("粘贴","paste:","v"),("全选","selectAll:","a")] {
            edits.addItem(withTitle:name,action:NSSelectorFromString(cmd),keyEquivalent:key)
        }
        NSApp.mainMenu = main
        bar = NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
        bar.button?.image = NSImage(systemSymbolName:"person.2.fill",accessibilityDescription:"多账号助手")
        bar.button?.imagePosition = .imageLeading
        bar.button?.toolTip = "Codex 多账号助手"
        menu.delegate = self
        bar.menu = menu
        NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(update),name:NSWorkspace.didActivateApplicationNotification,object:nil)
        for event in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(update),name:event,object:nil)
        }
        NotificationCenter.default.addObserver(self,selector:#selector(update),name:NSApplication.didBecomeActiveNotification,object:nil)
        showPanel()
    }
    @objc func update() {
        renderDashboard()
    }
    func menuNeedsUpdate(_ menu:NSMenu) {
        update()
        menu.removeAllItems()
        func row(_ title:String,_ action:Selector? = nil) {
            let item = menu.addItem(withTitle:title,action:action,keyEquivalent:"")
            item.target = self
        }
        row("显示助手窗口",#selector(showPanel))
        row(dashboard.message)
        for p in Profile.visible {
            row(p.displayName+(fastInstance(p.id)==nil ? "":" · 快切"),busy ? nil : #selector(choose(_:)))
            menu.items.last?.representedObject=p.id
            menu.items.last?.state=instance(p.id)==nil ? .off : .on
        }
        menu.addItem(.separator())
        row("查看历史并接续工作…",#selector(history))
        row("编辑交接笔记…",#selector(note))
        row("复制交接笔记",#selector(copyNote))
        menu.addItem(.separator())
        row("使用说明与注意事项",#selector(help))
        row("退出助手（保留客户端）",#selector(quit))
    }
    @discardableResult func alert(_ title:String,_ message:String,_ proceed:String? = nil) -> Bool {
        let box = NSAlert()
        box.messageText = title
        box.informativeText = message
        box.addButton(withTitle:proceed ?? "知道了")
        if proceed != nil {box.addButton(withTitle:"取消")}
        NSApp.activate()
        return box.runModal() == .alertFirstButtonReturn
    }
    @objc func help(){
        alert("使用说明","添加账号后点击对应行的切换账号，首次登录在官方窗口完成。切换前保存工作、停止所有任务，退出使用同一历史库的 CLI 或插件。\n\n可将空环境加入主历史库。加入后共享所有本地会话、索引与部分状态，不共享登录文件。归档、编辑、删除会影响所有共享账号。仅用于本人同一信任范围的账号。每次切换时补齐本地项目、排序和对话归属，不传播删除。新账号登录并初始化后，下次切入时同步。侧栏可能按账号过滤，可在历史与续聊中打开原对话。\n\n双窗口快切（实验）在账号菜单中启用，使用单独的登录和历史目录。首次需登录，发送前核对账号。退出快切窗口后可恢复普通切换。\n\n额度由本机官方 CLI 按需查询，时间为本地时间。移除仅隐藏，不注销。备份不含登录文件和项目源码。")
    }
    func stop(_ reason:String) {
        busy = false
        update()
        alert("已停止切换",reason)
    }
    func launch(_ label:String) {
        guard !busy else {return}
        guard let profile=Profile.visible.first(where:{$0.id==label}) else{return}
        let before = clients
        if let keep=instance(label){
            if let fast=fastProfile,FastWindow.hasTask(root.appendingPathComponent("Home-Fast-"+fast.id)){
                stop("快切窗口仍有任务或暂时无法核实，请稍后再试。");return
            }
            keep.activate(options:[]);return
        }
        guard before.count<=1, fastProfile == nil else {stop("普通切换前请先保存并退出快切窗口。");return}
        guard Bundle(url:client)?.bundleIdentifier == bundle else {alert("未找到客户端","请将官方 Codex 或 ChatGPT 桌面客户端安装到应用程序目录。");return}
        shareRequested=false
        if label != "A" && !profile.shared {
            guard !fm.fileExists(atPath:profile.home.appendingPathComponent(".companion-shared").path) else {stop("共享链接不完整，请检查备份。");return}
            let box=NSAlert()
            box.messageText="为「"+profile.displayName+"」选择历史库"
            box.informativeText="共享会把主环境全部本地对话、项目索引和部分状态提供给此环境。后续修改与删除互相可见。只对自己的可信账号启用。首次连接前会备份，已有独立对话时停止。请先关闭其他 Codex 工具。"
            box.addButton(withTitle:"共享历史和项目")
            box.addButton(withTitle:"保持独立")
            box.addButton(withTitle:"取消")
            NSApp.activate()
            let result=box.runModal()
            if result == .alertThirdButtonReturn {return}
            shareRequested=result == .alertFirstButtonReturn
        }
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = false
        config.activates = true
        if label != "A" {
            do {config.environment = try environment(root,label)} catch {alert("无法准备独立目录",error.localizedDescription);return}
            guard let profile = config.environment["CODEX_ELECTRON_USER_DATA_PATH"] else {return}
            config.arguments = ["--user-data-dir=" + profile]
        }
        if before.isEmpty {prepare(profile,config);return}
        guard let old=before.first,old.bundleURL?.path==client.path else {stop("无法确认客户端路径。");return}
        if let source=current, FastWindow.hasTask(source.home) {stop("检测到运行中的任务或无法核实任务状态。请稍后再切换。");return}
        guard alert("重启并切换到「"+profile.displayName+"」？","请先保存工作，等待任务完成并退出相关 CLI。助手会请求客户端正常退出，不会强制结束进程。","确认切换") else{return}
        guard Set(before.map(identity)) == Set(clients.map(identity)) else {stop("窗口发生变化，请重新选择。");return}
        if let source=current, FastWindow.hasTask(source.home) {stop("任务状态已变化，请稍后再试。");return}
        busy = true
        progress = "正在等待客户端正常退出…"
        update()
        afterExit(old){ok in
            guard ok else {self.stop("客户端未退出或已取消退出。没有启动其他环境。");return}
            self.prepare(profile,config)
        }
    }
    func prepare(_ p:Profile,_ config:NSWorkspace.OpenConfiguration){
        guard clients.isEmpty else {stop("仍有客户端在运行。");return}
        if !shareRequested && !p.shared {start(p.id,config);return}
        busy=true;progress="正在校验历史库并同步项目…";update()
        DispatchQueue.global(qos:.userInitiated).async {
            let idle={NSRunningApplication.runningApplications(withBundleIdentifier:bundle).allSatisfy{$0.isTerminated}}
            do {
                if p.id != "A" {try Library.connect(p.home,allowed:idle)}
            } catch {
                DispatchQueue.main.async {self.stop(error.localizedDescription)}
                return
            }
            let result=Result {try ProjectSync.merge(ProjectSync.sources(for:p),into:p.home,showLocal:p.id=="B",allowed:idle)}
            DispatchQueue.main.async {
                if case .failure(let e)=result {
                    guard self.alert("项目同步未完成",e.localizedDescription+" 可以保留现有设置并继续启动。","继续启动") else {self.busy=false;self.update();return}
                }
                self.start(p.id,config)
            }
        }
    }
    func start(_ label:String,_ config:NSWorkspace.OpenConfiguration) {
        guard clients.isEmpty else {stop("检测到其他客户端仍在运行。");return}
        busy = true
        progress = "正在启动客户端…"
        update()
        NSWorkspace.shared.openApplication(at:client,configuration:config){ p,error in
            DispatchQueue.main.async {
                guard let p, p.bundleIdentifier == bundle else {
                    self.stop(error?.localizedDescription ?? "启动失败，请重新选择环境。");return
                }
                self.checkLaunch(p,label,config.environment,0)
            }
        }
    }
    func checkLaunch(_ p:NSRunningApplication,_ label:String,_ env:[String:String],_ seconds:Int) {
        if p.isTerminated {
            busy = false
            update()
            alert("客户端启动后已退出","请从助手重新启动所需环境。")
            return
        }
        if seconds >= 4 && (label == "A" || populated(env)) {
            guard clients.count == 1 else {stop("客户端数量发生变化，请核对后重新选择。");return}
            prefs.set(identity(p),forKey:label)
            busy = false
            update()
            return
        }
        if seconds >= 25 {
            busy = false
            update()
            let missing = env.values.filter { (try? fm.contentsOfDirectory(atPath:$0).isEmpty) != false }.map {URL(fileURLWithPath:$0).lastPathComponent}
            alert("环境目录尚未就绪","等待 25 秒后仍未检测到写入：" + missing.joined(separator:"、") + "。请关闭新窗口，不要登录或退出账号。")
            return
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+1){self.checkLaunch(p,label,env,seconds+1)}
    }
    lazy var browser = History()
    @objc func history(){browser.loadList()}
    var noteURL:URL {root.appendingPathComponent("交接笔记.txt")}
    func readNote()->String {
        (try? String(contentsOf:noteURL,encoding:.utf8)) ?? ""
    }
    @objc func note(){
        let box = NSAlert()
        box.messageText = "本机交接笔记"
        box.informativeText = "各环境共用这一份笔记。请勿填写密码或密钥。"
        let scroll = NSScrollView(frame:NSRect(x:0,y:0,width:420,height:230))
        scroll.hasVerticalScroller = true
        let t = NSTextView(frame:scroll.bounds)
        t.isRichText = false
        t.font = .systemFont(ofSize:14)
        t.textContainerInset = NSSize(width:8,height:8)
        t.string = readNote()
        if t.string.isEmpty { t.string = "项目目录：\n当前目标：\n已完成：\n已修改文件：\n验证结果：\n下一步：" }
        scroll.documentView = t
        box.accessoryView = scroll
        box.addButton(withTitle:"保存")
        box.addButton(withTitle:"取消")
        box.window.initialFirstResponder = t
        NSApp.activate()
        if box.runModal() == .alertFirstButtonReturn {
            do {
                try fm.createDirectory(at:root,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
                try t.string.write(to:noteURL,atomically:true,encoding:.utf8)
            } catch {alert("保存失败",error.localizedDescription)}
        }
    }
    @objc func copyNote(){
        let s = readNote()
        guard !s.isEmpty else {note();return}
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s,forType:.string)
    }
    func applicationShouldTerminate(_ sender:NSApplication)->NSApplication.TerminateReply {busy ? .terminateCancel : .terminateNow}
    @objc func quit(){NSApp.terminate(nil)}
}
#if !DISTRIBUTION
if CommandLine.arguments.contains("--backup-main") {
    do {let dir=try Library.backup();print(dir.path,try LocalThread.list("backup",dir).count);exit(0)} catch {print(error);exit(1)}
}
if CommandLine.arguments.contains("--test-fast") {
    try FastWindow.test()
    exit(0)
}
if CommandLine.arguments.contains("--test-projects") {
    do {try ProjectSync.fixture();exit(0)}catch{print(error);exit(1)}
}
if CommandLine.arguments.contains("--sync-inactive-projects") {
    let apps=NSRunningApplication.runningApplications(withBundleIdentifier:bundle)
    guard apps.count==1,let a=apps.first,identity(a)==prefs.string(forKey:"A"),let b=Profile.visible.first(where:{$0.id=="B"}),b.shared else {exit(2)}
    do {
        let counts=try ProjectSync.merge([primary],into:b.home,showLocal:true) {
            let running=NSRunningApplication.runningApplications(withBundleIdentifier:bundle)
            return running.count==1 && running.first?.processIdentifier==a.processIdentifier && !a.isTerminated
        }
        print("Synced projects",counts.0,"thread assignments",counts.1);exit(0)
    }catch{print(error);exit(1)}
}
if CommandLine.arguments.count==3 && CommandLine.arguments[1]=="--fixture" {
    do {try fixture(URL(fileURLWithPath:CommandLine.arguments[2]));exit(0)} catch {print(error);exit(1)}
}
if CommandLine.arguments.contains("--test") {
    let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer {try? fm.removeItem(at:temp)}
    let env = try environment(temp)
    precondition(!populated(env) && Set(env.values).count == 2)
    for path in env.values {try Data().write(to:URL(fileURLWithPath:path).appendingPathComponent("probe"))}
    precondition(populated(env))
    precondition(Profile.Identity(email:"test@example.org",name:"test").display=="test@example.org")
    precondition(Profile.Identity(email:nil,name:"test").display=="test")
    print("directory and display checks passed")
    exit(0)
}
#endif
let app = NSApplication.shared
let helper = Helper()
app.delegate = helper
app.run()
