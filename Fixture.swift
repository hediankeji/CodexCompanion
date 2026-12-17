import Foundation
func fixture(_ base:URL)throws {
    let a=base.appendingPathComponent("A"),b=base.appendingPathComponent("B"),store=base.appendingPathComponent("backup")
    guard base.path.hasPrefix(fm.temporaryDirectory.path+"/tmp"),base.resolvingSymlinksInPath().path==base.path else {throw Notice("Invalid temporary directory")}
    let c=base.appendingPathComponent("C")
    try Library.mkdir(c)
    try fm.copyItem(at:a.appendingPathComponent("state_5.sqlite"),to:c.appendingPathComponent("state_5.sqlite"))
    do {try Library.connect(c,source:a,folder:store,allowed:{true});fatalError("accepted nonempty home")} catch {}
    do {try Library.connect(b,source:a,folder:store,allowed:{false});fatalError("ignored active client")} catch {}
    let snapshot=try Library.backup(source:a,folder:store)
    let count=try LocalThread.list("snapshot",snapshot).count
    precondition(count==1)
    try Library.connect(b,source:a,folder:store,allowed:{true})
    try Library.connect(b,source:a,folder:store,allowed:{true})
    precondition(Library.linked(b,source:a))
    let third=base.appendingPathComponent("D")
    try Library.connect(third,source:a,folder:store,allowed:{true})
    let messages=try LocalThread.list("D",third).first?.messages()
    precondition(messages?.first?.contains("hello-companion")==true)
    try Library.disconnect(third,source:a,folder:store)
    precondition(!Library.linked(third,source:a))
    try Library.disconnect(b,source:a,folder:store)
    let restored=try LocalThread.list("B",b)
    precondition(restored.isEmpty)
    try Library.connect(b,source:a,folder:store,allowed:{true})
    precondition(Quota.format(["primary":["usedPercent":17,"windowDurationMins":300]])?.contains("83%")==true)
    let sample=Reading(["primary":["usedPercent":88,"windowDurationMins":300,"resetsAt":Date().timeIntervalSince1970+3600],
                        "secondary":["usedPercent":19,"windowDurationMins":10080,"resetsAt":Date().timeIntervalSince1970+86400]])!
    precondition(sample.short?.percent==12 && sample.week?.percent==81)
    let old=Reading(legacy:sample.raw)
    precondition(old?.short?.percent==12 && old?.week?.percent==81 && old?.short?.reset != nil)
    let decoded=try JSONDecoder().decode(Reading.self,from:JSONEncoder().encode(sample))
    precondition(decoded.week?.percent==81 && decoded.short?.percent==12)
    print("dashboard: legacy + live reading formats verified")
    print("verified backup, nonempty home protection, active client guard, 3 profiles, quota formatting")
}
