import AppKit
let fm = FileManager.default
let app=NSApplication.shared
let base = URL(fileURLWithPath:CommandLine.arguments[1])
let target = base.appendingPathComponent("Probe.app")
var first: NSRunningApplication?
func start(_ name:String) {
    let c=WindowFocus.configuration(["CODEX_HOME":base.appendingPathComponent(name).path,"CODEX_ELECTRON_USER_DATA_PATH":base.appendingPathComponent(name+"Data").path])
    if name=="B" { c.environment["REFUSE"]="1" }
    NSWorkspace.shared.openApplication(at:target,configuration:c) { p,e in
        guard let p else {print(e!);exit(1)}
        if name=="A" {
            first=p
            DispatchQueue.main.asyncAfter(deadline:.now()+0.4){
                start("Fast")
            }
            return
        }
        if name=="Fast" {
            DispatchQueue.main.asyncAfter(deadline:.now()+0.6){
                guard let original=first else{exit(1)}
                precondition(p.processIdentifier != original.processIdentifier)
                func step(_ i:Int) {
                    let dest=i%2==0 ? p:original
                    var cancelled=false
                    WindowFocus.bringForward(i%2==0 ? original:p,valid:{!cancelled}) {_ in fatalError("stale activation completed")}
                    cancelled=true
                    WindowFocus.bringForward(dest,valid:{true}) {ok in
                        guard ok,!p.isTerminated,!original.isTerminated else{print("focus missing",i);exit(4)}
                        if i<5 {step(i+1);return}
                        print("verified six offline focus changes, both processes retained")
                        afterExit(p){ok in
                            precondition(ok && !original.isTerminated)
                            afterExit(original){ok in
                                precondition(ok && original.isTerminated)
                                start("B")
                            }
                        }
                    }
                }
                step(0)
            }
            return
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+1){
            precondition(first!.processIdentifier != p.processIdentifier && first!.isTerminated && !p.isTerminated)
            for n in ["A","B","AData","BData"] {precondition(fm.fileExists(atPath:base.appendingPathComponent(n).path))}
            print("verified normal exit before restart, distinct processes and both profiles")
            afterExit(p,remaining:3){ok in
                precondition(!ok && !p.isTerminated)
                print("verified cancelled exit stops switching")
                exit(0)
            }
        }
    }
}
start("A")
DispatchQueue.main.asyncAfter(deadline:.now()+32){exit(2)}
RunLoop.main.run()
