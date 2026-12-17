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
    static func owns(_ pid:pid_t,_ desktop:String,_ home:URL)->Bool {
        let p=Process(),out=Pipe()
        p.executableURL=URL(fileURLWithPath:"/usr/sbin/lsof")
        p.arguments=["-nP","-a","-p",String(pid),"-Fn","-d","0-4096"]
        p.standardOutput=out;p.standardError=FileHandle.nullDevice
        do {try p.run()}catch{return false}
        let data=out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let paths=String(decoding:data,as:UTF8.self).split(separator:"\n")
        return p.terminationStatus==0 && [desktop,home.path].allSatisfy { path in
            guard let canonical=realpath(path,nil) else{return false}
            defer{free(canonical)}
            let prefix="n"+String(cString:canonical)+"/"
            return paths.contains{$0.hasPrefix(prefix)}
        }
    }
}
extension Helper {
    func fastInstance(_ id:String)->NSRunningApplication? {
        clients.first{identity($0)==prefs.string(forKey:"fast."+id)}
    }
    var fastProfile:Profile? {Profile.visible.first{fastInstance($0.id) != nil}}
    func fastSwitch(_ id:String){
        guard !busy,let target=Profile.visible.first(where:{$0.id==id}) else{return}
        let warm=fastInstance(id)
        let source=current
        guard clients.count==(source==nil ? 0:1)+(warm==nil ? 0:1),
              source != nil || warm != nil,source?.id != id,
              clients.allSatisfy({$0.bundleURL?.path==client.path}) else {
            alert("暂时无法快切","请保留一个由助手启动的主窗口，并退出其他快切窗口。可使用普通切换。");return
        }
        if warm==nil && !alert("为「"+target.displayName+"」打开独立快切窗口？","保留主窗口，首次请在新窗口登录目标账号。快切窗口单独保存对话和项目，不自动复制登录信息。请勿在两个窗口同时编辑同一文件。","打开快切窗口"){return}
        let env:[String:String]
        do {env=try FastWindow.directories(target)}catch{stop(error.localizedDescription);return}
        let home=URL(fileURLWithPath:env["CODEX_HOME"]!)
        let desktop=env["CODEX_ELECTRON_USER_DATA_PATH"]!
        guard warm != nil || (clients.count==1 && current?.id==source?.id) else{stop("主窗口发生变化。");return}
        let snapshot=Set(clients.map(identity))
        busy=true;progress="正在核对任务、账号和工作区…";update()
        DispatchQueue.global(qos:.userInitiated).async {
            var checked:FastWindow.Login?
            let problem:String? = {
                if let source,FastWindow.hasTask(source.home) {return "主窗口可能仍有任务，请等待任务完成。"}
                guard let expected=FastWindow.login(target.home) else{return "无法读取目标账号，请在普通环境登录后重试。"}
                checked=expected
                if warm==nil, fm.fileExists(atPath:home.appendingPathComponent("auth.json").path),
                   let saved=FastWindow.login(home),saved != expected {
                    return "快切目录保存了另一账号或工作区。请使用普通切换。"
                }
                if let warm {
                    guard FastWindow.owns(warm.processIdentifier,desktop,home) else{return "无法确认快切窗口的独立目录。"}
                    guard let actual=FastWindow.login(home),actual==expected else{return "快切目录的账号或工作区不匹配。请在独立窗口完成正确登录后重试。"}
                }
                return nil
            }()
            let expected=checked
            DispatchQueue.main.async {
                guard snapshot==Set(self.clients.map(identity)),warm != nil || self.current?.id==source?.id else{self.stop("窗口状态变化，请重试。");return}
                if let problem {self.stop(problem);return}
                if let warm {
                    guard warm.activate(options:[]) else{self.stop("无法激活快切窗口。");return}
                    self.busy=false;self.lastRefresh="快切目录账号和工作区已核对";self.summary="发送前请核对窗口内登录账号，额度请点刷新全部额度。";self.update()
                    return
                }
                if let source,FastWindow.hasTask(source.home){self.stop("主窗口有新任务，请稍后再试。");return}
                if let expected {self.openFast(target,env,snapshot,expected)}else{self.stop("账号未确认。")}
            }
        }
    }
    private func openFast(_ target:Profile,_ env:[String:String],_ before:Set<String>,_ expected:FastWindow.Login){
        let config=NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance=true
        config.activates=false
        config.environment=env
        let desktop=env["CODEX_ELECTRON_USER_DATA_PATH"]!
        config.arguments=["--user-data-dir="+desktop]
        progress="正在启动独立窗口…";update()
        NSWorkspace.shared.openApplication(at:client,configuration:config){app,_ in
            guard let app,app.bundleIdentifier==bundle,app.bundleURL?.path==client.path,!before.contains(identity(app)) else {
                self.stop("客户端未创建独立进程。主窗口已保留，可使用普通切换。");return
            }
            let pid=app.processIdentifier
            DispatchQueue.global(qos:.userInitiated).async {
                var found=false
                for _ in 0..<50 {
                    Thread.sleep(forTimeInterval:0.5)
                    if FastWindow.owns(pid,desktop,URL(fileURLWithPath:env["CODEX_HOME"]!)){found=true;break}
                }
                let verified=found
                let home=URL(fileURLWithPath:env["CODEX_HOME"]!)
                let actual=found && fm.fileExists(atPath:home.appendingPathComponent("auth.json").path) ? FastWindow.login(home):nil
                DispatchQueue.main.async {
                    guard verified,!app.isTerminated,Set(self.clients.map(identity))==before.union([identity(app)]) else{
                        self.stop("无法确认独立窗口，未标记为快切成功。请核对窗口后再试。");return
                    }
                    prefs.set(identity(app),forKey:"fast."+target.id)
                    self.busy=false
                    self.lastRefresh=actual==expected ? "快切目录账号和工作区已核对":"独立窗口已打开 · 请核对登录"
                    self.summary="首次请登录目标账号，随后点击快切到窗口核验。"
                    self.update()
                    guard actual==nil || actual==expected else{self.stop("独立窗口登录了其他账号，请先核对身份。");return}
                    if !app.activate(options:[]){self.stop("窗口已启动，请手动选择快切窗口。")}
                }
            }
        }
    }
}
#if !DISTRIBUTION
extension FastWindow {
    static func test()throws {
        if CommandLine.arguments.count==5,CommandLine.arguments[2]=="--check-window",let pid=Int32(CommandLine.arguments[3]){
            let dir=URL(fileURLWithPath:CommandLine.arguments[4])
            guard owns(pid,dir.appendingPathComponent("Desktop").path,dir.appendingPathComponent("Home")) else{throw Notice("unverified")}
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
