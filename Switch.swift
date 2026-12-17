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
