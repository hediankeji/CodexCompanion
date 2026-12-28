import AppKit

func activateCompanion() {
    if #available(macOS 14, *) {
        NSApp.activate()
    } else {
        NSApp.activate(ignoringOtherApps:true)
    }
}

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
    let syncCache=SessionSync.Cache(file:root.appendingPathComponent("Sync/cache-v1.json"))
    let retryQueue=RetryQueue(defaults:prefs)
    let syncQueue=DispatchQueue(label:"local.waiting.companion.sync",qos:.utility)
    private let tokenLock=NSLock()
    private var generation=UUID()
    var syncToken:UUID {
        get {tokenLock.withLock{generation}}
        set {tokenLock.withLock{generation=newValue}}
    }
    var syncSummary:String?,syncDetail:String?
    var syncWarning=false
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
    var focusTicket=UUID()
    var opening=[String:UUID]()
    var busy = false
    let menu = NSMenu()
    var clients:[NSRunningApplication] { NSRunningApplication.runningApplications(withBundleIdentifier:bundle).filter{ !$0.isTerminated } }
    func instance(_ label:String) -> NSRunningApplication? {
        clients.first { identity($0) == prefs.string(forKey:label) }
    }
    // Reassociate windows after an external restart only when both directories match.
    func recoverWindows() {
        let known=Profile.visible
        let candidates=clients.filter{app in
            app.bundleURL?.path==client.path && !known.contains{p in
                [p.id,"fast."+p.id].contains{prefs.string(forKey:$0)==identity(app)}
            }
        }
        for app in candidates {
            DispatchQueue.global(qos:.utility).async {
                for p in known {
                    for fast in [false,true] {
                        let key=fast ? "fast."+p.id:p.id
                        let home=fast ? p.fastHome:p.home
                        let desktop=fast ? root.appendingPathComponent("Desktop-Fast-"+p.id) :
                            (p.id=="A" ? root.deletingLastPathComponent().appendingPathComponent("Codex"):root.appendingPathComponent("Desktop-"+p.id))
                        guard fm.fileExists(atPath:desktop.path),WindowFocus.owns(app.processIdentifier,desktop.path,home) else{continue}
                        DispatchQueue.main.async {
                            guard !app.isTerminated,self.clients.contains(app),
                                  !self.clients.contains(where:{identity($0)==prefs.string(forKey:key)}) else{return}
                            prefs.set(identity(app),forKey:key)
                            if fast {prefs.set(true,forKey:"preferFast."+p.id)}
                            self.update()
                        }
                        return
                    }
                }
            }
        }
    }
    @objc func windowLaunched(_ n:Notification) {
        guard (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier==bundle else{return}
        DispatchQueue.main.asyncAfter(deadline:.now()+5){self.recoverWindows()}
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
        NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(windowLaunched(_:)),name:NSWorkspace.didLaunchApplicationNotification,object:nil)
        recoverWindows()
        scheduleRetry()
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
            row(p.displayName+(fastInstance(p.id)==nil ? "":" · 快切"),#selector(choose(_:)))
            menu.items.last?.representedObject=p.id
            menu.items.last?.state=instance(p.id)==nil ? .off : .on
        }
        menu.addItem(.separator())
        let direct=NSMenu()
        for p in Profile.visible {
            let item=direct.addItem(withTitle:p.nickname,action:#selector(onlySwitch(_:)),keyEquivalent:"")
            item.target=self;item.representedObject=p.id
        }
        menu.addItem(withTitle:"仅切换，不同步",action:nil,keyEquivalent:"").submenu=direct
        row("同步项目和会话",busy ? nil : #selector(manualSync))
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
        activateCompanion()
        return box.runModal() == .alertFirstButtonReturn
    }
    @objc func help(){
        alert("使用说明","点击「保存并登录」后，助手会用独立环境打开官方客户端，请在官方窗口登录。默认切换会保留原窗口。菜单栏「仅切换，不同步」可直接返回。只有选择「退出并重启切换」时才请求原窗口退出，重启前请保存并结束任务。\n\n切换成功后，助手在后台同步。可在副账号菜单中启用与主账号同步，仅限同一信任范围。底栏「同步」可手动重试。不同账号独立保存会话，冲突保留两份。官方侧栏可能按账号过滤。\n\n双窗口快切（实验）在账号菜单中启用，使用单独的登录和历史目录。首次需登录，发送前核对账号。退出快切窗口后可恢复普通切换。\n\n额度由本机官方 CLI 按需查询，时间为本地时间。移除仅隐藏，不注销。备份不含登录文件和项目源码。")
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
        if instance(label) != nil {
            switchWindow(label,fast:false)
            return
        }
        if before.count>1 && fastInstance(label) != nil {fastSwitch(label);return}
        guard before.count<=1 else {stop("普通切换前请保存并退出多余窗口。");return}
        guard Bundle(url:client)?.bundleIdentifier == bundle else {alert("未找到客户端","请将官方客户端安装到应用程序目录。");return}
        if profile.hasLegacyLinks {
            do {try Library.validate(profile.home)}
            catch {
                if alert("旧共享库暂时不可用",error.localizedDescription+" 可保留原目录，使用独立快切窗口登录。","打开独立窗口"){fastSwitch(label)}
                return
            }
        }
        let departing=current?.home ?? fastProfile?.fastHome
        if !before.isEmpty && departing==nil {
            recoverWindows()
            guard alert("尚未确认当前窗口的目录","请先核对当前窗口，确认任务已完成。客户端可取消退出。","继续切换") else{return}
        }
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = false
        config.activates = true
        if label != "A" {
            do {config.environment = try environment(root,label)} catch {alert("无法准备独立目录",error.localizedDescription);return}
            guard let profile = config.environment["CODEX_ELECTRON_USER_DATA_PATH"] else {return}
            config.arguments = ["--user-data-dir=" + profile]
        }
        if before.isEmpty {start(label,config);return}
        guard let old=before.first,old.bundleURL?.path==client.path else {stop("无法确认客户端路径。");return}
        if let departing, FastWindow.hasTask(departing) {stop("检测到运行中的任务或无法核实任务状态。请稍后再切换。");return}
        guard alert("重启并切换到「"+profile.displayName+"」？","请先保存工作，等待任务完成并退出相关 CLI。助手会请求客户端正常退出，不会强制结束进程。","确认切换") else{return}
        guard Set(before.map(identity)) == Set(clients.map(identity)) else {stop("窗口发生变化，请重新选择。");return}
        if let departing, FastWindow.hasTask(departing) {stop("任务状态已变化，请稍后再试。");return}
        busy = true
        syncToken=UUID();syncSummary=nil;syncDetail=nil;syncWarning=false
        progress = "正在等待客户端正常退出…"
        update()
        afterExit(old){ok in
            guard ok else {self.stop("客户端未退出或已取消退出。没有启动其他环境。");return}
            self.start(label,config)
        }
    }
    func start(_ label:String,_ config:NSWorkspace.OpenConfiguration) {
        guard clients.isEmpty else {stop("检测到其他客户端仍在运行。");return}
        busy = true
        syncToken=UUID();syncSummary=nil;syncDetail=nil;syncWarning=false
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
            guard p.bundleURL?.path==client.path,clients.first?.processIdentifier==p.processIdentifier else {stop("目标窗口已变化，请核对账号。");return}
            prefs.set(identity(p),forKey:label)
            prefs.set(false,forKey:"preferFast."+label)
            busy = false
            update()
            if let profile=Profile.visible.first(where:{$0.id==label}) {syncAfterLaunch(profile,p)}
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
        activateCompanion()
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
if CommandLine.arguments.count==3 && CommandLine.arguments[1]=="--independent-fixture" {
    do {try independentFixture(URL(fileURLWithPath:CommandLine.arguments[2]));exit(0)} catch {print(error);exit(1)}
}
if CommandLine.arguments.count==3 && CommandLine.arguments[1]=="--fixture" {
    do {try fixture(URL(fileURLWithPath:CommandLine.arguments[2]));exit(0)} catch {print(error);exit(1)}
}
if CommandLine.arguments.contains("--test") {
    let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer {try? fm.removeItem(at:temp)}
    let env = try environment(temp)
    try testHistoryCheck(temp)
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
