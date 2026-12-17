import AppKit
let fm = FileManager.default
let base = URL(fileURLWithPath:CommandLine.arguments[1])
let target = base.appendingPathComponent("Probe.app")
var first: NSRunningApplication?
func start(_ name:String) {
    let c = NSWorkspace.OpenConfiguration()
    c.createsNewApplicationInstance = false
    c.activates = false
    c.environment = ["CODEX_HOME":base.appendingPathComponent(name).path,"CODEX_ELECTRON_USER_DATA_PATH":base.appendingPathComponent(name+"Data").path]
    if name=="B" { c.environment["REFUSE"]="1" }
    NSWorkspace.shared.openApplication(at:target,configuration:c) { p,e in
        guard let p else {print(e!);exit(1)}
        if name=="A" {
            first=p
            DispatchQueue.main.asyncAfter(deadline:.now()+0.4){
                afterExit(p){ok in
                    precondition(ok && p.isTerminated)
                    start("B")
                }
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
DispatchQueue.main.asyncAfter(deadline:.now()+10){exit(2)}
RunLoop.main.run()
