import AppKit

// Only request normal termination. Never launch on a timeout or a changed process set.
func afterExit(_ old:NSRunningApplication, remaining:Int = 150,
               complete:@escaping (Bool)->Void) {
    if !old.isTerminated && !old.terminate() {
        complete(false)
        return
    }
    func poll(_ n:Int) {
        if old.isTerminated { complete(true);return }
        if n <= 0 { complete(false);return }
        DispatchQueue.main.asyncAfter(deadline:.now()+0.2){poll(n-1)}
    }
    poll(remaining)
}

// Window focus is a local operation. It never depends on CLI or database access.
enum WindowFocus {
    static func activate(_ app:NSRunningApplication)->Bool {
        guard !app.isTerminated else{return false}
        if app.isHidden {_=app.unhide()}
        if #available(macOS 14,*) {NSApp?.yieldActivation(to:app)}
        return app.activate(options:[.activateAllWindows]) || app.isActive
    }
    // Require two consecutive observations of the requested process. A newer
    // user action invalidates the entire retry chain, including its completion.
    static func bringForward(_ app:NSRunningApplication,valid:@escaping ()->Bool,
                             completion:@escaping (Bool)->Void) {
        func poll(_ step:Int,_ seen:Bool) {
            guard valid() else{return}
            guard !app.isTerminated,step<80 else{completion(false);return}
            let active=app.isFinishedLaunching && app.isActive &&
                NSWorkspace.shared.frontmostApplication?.processIdentifier==app.processIdentifier
            if active && seen {completion(true);return}
            if !active && [0,2,5,10,20,35,55,72].contains(step) {
                _=activate(app)
            }
            DispatchQueue.main.asyncAfter(deadline:.now()+0.15){poll(step+1,active)}
        }
        poll(0,false)
    }
    static func configuration(_ env:[String:String])->NSWorkspace.OpenConfiguration {
        let c=NSWorkspace.OpenConfiguration()
        c.createsNewApplicationInstance=true
        c.activates=false
        if let desktop=env["CODEX_ELECTRON_USER_DATA_PATH"] {
            c.environment=env
            c.arguments=["--user-data-dir="+desktop]
        }
        return c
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
