import AppKit
import SQLite3

// A second desktop instance has its own login, browser data and history.
// Never drive an unrelated CLI process to change the desktop's credentials.
enum FastWindow {
    struct Login:Equatable {
        let user:String, workspace:String
        init?(_ response:[String:Any]?) {
            guard let id=response?["activeSessionId"] as? String,!id.isEmpty,
                  let sessions=response?["sessions"] as? [[String:Any]],
                  sessions.filter({$0["isActive"] as? Bool == true}).count==1,
                  let row=sessions.first(where:{$0["sessionId"] as? String==id}),
                  row["isActive"] as? Bool == true,
                  let u=row["userId"] as? String,!u.isEmpty,
                  let w=row["selectedWorkspaceAccountId"] as? String,!w.isEmpty else{return nil}
            user=u;workspace=w
        }
    }
    static func login(_ home:URL)->Login? {
        Login(Quota.request(home,method:"accountSession/list"))
    }
    static func hasTask(_ home:URL)->Bool {
        let file=home.appendingPathComponent("thread_history_1.sqlite")
        guard fm.fileExists(atPath:file.path) else{return false}
        guard let rows=try? LocalThread.query(file,"""
        SELECT thread_id FROM thread_turns t WHERE status='inProgress'
        AND NOT EXISTS (SELECT 1 FROM thread_turns n WHERE n.thread_id=t.thread_id AND n.rollout_ordinal>t.rollout_ordinal)
        """) else{return true}
        for row in rows {
            guard let id=row.first,UUID(uuidString:id) != nil else{return true}
            let path=home.appendingPathComponent("thread-writer-locks/"+id+".lock").path
            let fd=open(path,O_RDONLY|O_NOFOLLOW|O_NONBLOCK)
            if fd<0 {if errno==ENOENT {continue};return true}
            defer{close(fd)}
            if flock(fd,LOCK_SH|LOCK_NB) != 0 {return true}
            flock(fd,LOCK_UN)
        }
        return false
    }
    static func directories(_ p:Profile)throws->[String:String] {
        let env=try environment(root,"Fast-"+p.id)
        for key in Library.paths+["auth.json",".codex-global-state.sqlite",".companion-shared"] {
            let file=URL(fileURLWithPath:env["CODEX_HOME"]!).appendingPathComponent(key)
            if (try? fm.destinationOfSymbolicLink(atPath:file.path)) != nil ||
                (key==".companion-shared" && fm.fileExists(atPath:file.path)) {
                throw Notice("快切目录包含共享链接，已停止。")
            }
        }
        return env
    }

}
extension Helper {
    func fastInstance(_ id:String)->NSRunningApplication? {
        clients.first{identity($0)==prefs.string(forKey:"fast."+id)}
    }
    var fastProfile:Profile? {Profile.visible.first{fastInstance($0.id) != nil}}
    func fastSwitch(_ id:String,sync:Bool=true) {
        guard let profile=Profile.visible.first(where:{$0.id==id}) else{return}
        if fastInstance(id)==nil && !fm.fileExists(atPath:profile.fastHome.appendingPathComponent("auth.json").path) {
            guard alert("打开独立快切窗口？","保留当前客户端。首次请在新窗口登录目标账号，发送前请核对身份。","打开") else{return}
        }
        switchWindow(id,fast:true,sync:sync)
    }

    // Never shut down a working client to bring up another independent home.
    func switchWindow(_ id:String,fast requested:Bool?=nil,sync:Bool=true) {
        guard let profile=Profile.visible.first(where:{$0.id==id}) else{return}
        let regular=instance(id),warm=fastInstance(id)
        let preferred=prefs.bool(forKey:"preferFast."+id)
        let fast=requested ?? (regular==nil ? warm != nil || preferred : warm != nil && preferred)
        let key=fast ? "fast."+id:id
        if opening[key] != nil && (fast ? warm:regular)==nil {
            syncSummary="窗口正在启动，原窗口仍可使用";update();return
        }
        let ticket=UUID()
        focusTicket=ticket
        syncToken=UUID()
        syncSummary=nil;syncDetail=nil;syncWarning=false
        if let app=fast ? warm:regular {
            focus(profile,app,fast:fast,sync:sync,ticket:ticket)
            return
        }
        let url=client
        guard Bundle(url:url)?.bundleIdentifier==bundle else {
            alert("找不到官方客户端","已保留当前窗口。请检查应用程序目录。");return
        }
        if !fast && (profile.hasLegacyLinks || (id=="A" && Profile.all.contains(where:{$0.hasLegacyLinks && instance($0.id) != nil}))) {
            if alert("旧环境使用共享库","并行打开同一历史库可能损坏数据。可以保留当前窗口，在独立快切目录登录。","打开独立窗口"){fastSwitch(id,sync:sync)}
            return
        }
        let env:[String:String]
        do {env = fast ? try FastWindow.directories(profile) : (id=="A" ? [:]:try environment(root,id))}
        catch {alert("无法准备目标目录",error.localizedDescription+" 当前窗口已保留。");return}
        let before=Set(clients.map(identity))
        opening[key]=ticket
        syncSummary="正在打开目标窗口，原窗口已保留";update()
        NSWorkspace.shared.openApplication(at:url,configuration:WindowFocus.configuration(env)){ app,error in
            DispatchQueue.main.async {
                guard self.opening[key]==ticket else{self.recoverWindows();return}
                self.opening[key]=nil
                guard let app,app.bundleIdentifier==bundle,app.bundleURL?.path==url.path,
                      !before.contains(identity(app)),!app.isTerminated else {
                    self.recoverWindows()
                    guard self.focusTicket==ticket else{return}
                    self.syncSummary="未打开新窗口 · 原窗口已保留"
                    self.syncDetail=error?.localizedDescription ?? "请重试，或从 Dock 选择已有窗口。"
                    self.syncWarning=true;self.update();return
                }
                prefs.set(identity(app),forKey:key)
                if self.focusTicket==ticket {
                    self.focus(profile,app,fast:fast,sync:sync,ticket:ticket)
                } else {self.update()}
            }
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+20) {
            guard self.opening[key]==ticket else{return}
            self.opening[key]=nil
            self.recoverWindows()
            if self.focusTicket==ticket {
                self.focusTicket=UUID()
                self.syncSummary="启动超时 · 原窗口已保留，可重试";self.syncWarning=true;self.update()
            }
        }
    }
    private func focus(_ profile:Profile,_ app:NSRunningApplication,fast:Bool,sync:Bool,ticket:UUID) {
        WindowFocus.bringForward(app,valid:{self.focusTicket==ticket}) {ok in
            guard ok else {
                self.syncSummary="未确认目标在前台 · 原窗口已保留"
                self.syncWarning=true;self.update();return
            }
            prefs.set(fast,forKey:"preferFast."+profile.id)
            if !fast {prefs.set(profile.id,forKey:"lastWindow")}
            self.syncSummary="已切到目标窗口 · 请核对账号"
            self.update()
            if sync {self.syncAfterLaunch(profile,app,fast:fast)}
        }
    }
}
#if !DISTRIBUTION
extension FastWindow {
    static func test()throws {
        if CommandLine.arguments.count==5,CommandLine.arguments[2]=="--check-window",let pid=Int32(CommandLine.arguments[3]){
            let dir=URL(fileURLWithPath:CommandLine.arguments[4])
            guard WindowFocus.owns(pid,dir.appendingPathComponent("Desktop").path,dir.appendingPathComponent("Home")) else{throw Notice("unverified")}
            print("independent desktop and home verified")
        }
        func response(_ workspace:String)->[String:Any] {
            ["activeSessionId":"x","sessions":[["sessionId":"x","isActive":true,"userId":"user","selectedWorkspaceAccountId":workspace]]]
        }
        precondition(Login(nil)==nil && Login(response(""))==nil && Login(response("A")) != Login(response("B")))
        let dir=fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? fm.removeItem(at:dir)}
        try Library.mkdir(dir.appendingPathComponent("thread-writer-locks"))
        let id=UUID().uuidString
        var db:OpaquePointer?
        precondition(sqlite3_open(dir.appendingPathComponent("thread_history_1.sqlite").path,&db)==SQLITE_OK)
        defer{sqlite3_close(db)}
        precondition(sqlite3_exec(db,"CREATE TABLE thread_turns(thread_id TEXT,status TEXT,rollout_ordinal INT); INSERT INTO thread_turns VALUES ('"+id+"','inProgress',1)",nil,nil,nil)==SQLITE_OK)
        let fd=open(dir.appendingPathComponent("thread-writer-locks/"+id+".lock").path,O_CREAT|O_RDWR,0o600)
        defer{close(fd)}
        precondition(fd>=0 && !hasTask(dir) && flock(fd,LOCK_EX|LOCK_NB)==0 && hasTask(dir))
        precondition(sqlite3_exec(db,"INSERT INTO thread_turns VALUES ('"+id+"','completed',2)",nil,nil,nil)==SQLITE_OK && !hasTask(dir))
        print("login, workspace, active task and stale turn checks passed")
        if CommandLine.arguments.contains("--check-profiles"){
            let logins=Profile.visible.compactMap{login($0.home)}
            print("verified login count",logins.count,"active task detected",hasTask(primary))
        }
    }
}
#endif
