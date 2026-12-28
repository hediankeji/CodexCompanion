import Foundation
import SQLite3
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
    let index=third.appendingPathComponent("session_index.jsonl")
    let local=Data("local-index".utf8)
    try fm.removeItem(at:index)
    try fm.createSymbolicLink(at:index,withDestinationURL:b.appendingPathComponent("session_index.jsonl"))
    do {try Library.disconnect(third,source:a,folder:store);fatalError("accepted wrong link")} catch {}
    try fm.removeItem(at:index)
    try local.write(to:index)
    precondition(!Library.linked(third,source:a) && Library.hasLocalIndex(third,source:a))
    try Library.disconnect(third,source:a,folder:store)
    let saved=try fm.contentsOfDirectory(at:store,includingPropertiesForKeys:nil).first{$0.lastPathComponent.hasPrefix("Index-D-")}!
    let bytes=try Data(contentsOf:saved.appendingPathComponent("session_index.jsonl"))
    precondition(bytes==local && !fm.fileExists(atPath:index.path))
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


func testHistoryCheck(_ dir:URL)throws {
    let staged=dir.appendingPathComponent("staged.sqlite")
    let file=dir.appendingPathComponent("state_5.sqlite")
    var db:OpaquePointer?
    precondition(sqlite3_open(staged.path,&db)==SQLITE_OK)
    precondition(sqlite3_exec(db,"PRAGMA journal_mode=WAL; CREATE TABLE sample(id INTEGER)",nil,nil,nil)==SQLITE_OK)
    sqlite3_close(db)
    let sql="SELECT count(*) FROM sample"
    do {
        try Library.check(file,sql)
        fatalError("accepted missing database")
    } catch let error as HistoryReadError {
        precondition(error.code & 0xff == SQLITE_CANTOPEN && !fm.fileExists(atPath:file.path))
    }
    DispatchQueue.global().asyncAfter(deadline:.now()+0.2) {
        try! fm.moveItem(at:staged,to:file)
    }
    try Library.check(file,sql)
    do {
        _ = try LocalThread.query(file,"INSERT INTO sample VALUES (1)",allowWALRecovery:true)
        fatalError("recovery connection allowed a write")
    } catch let error as HistoryReadError {
        precondition(error.code & 0xff == SQLITE_READONLY)
    }
    do {
        try Library.check(file,"SELECT 1")
        fatalError("accepted nonzero count")
    } catch is Notice {}
    print("history retry and fail-closed checks passed")
}

func independentFixture(_ base:URL)throws {
    guard base.path.hasPrefix(fm.temporaryDirectory.path+"/tmp"),base.resolvingSymlinksInPath().path==base.path else {throw Notice("Invalid temporary directory")}
    let a=base.appendingPathComponent("A"),e=base.appendingPathComponent("E")
    let archive=base.appendingPathComponent("snapshots")
    let source=try SessionSync.catalog(a).first!
    let id=source.key
    let src=URL(fileURLWithPath:source.value)
    let relative=try SessionSync.relativePath(id,src.path)
    let compressed=try SessionSync.relativePath(id,src.path+".zst")
    let legacy=try SessionSync.relativePath(id,"/former/Home-B/"+relative)
    precondition(relative==compressed && relative==legacy)
    do {_=try SessionSync.relativePath(id,src.path+".other");fatalError("accepted unknown suffix")} catch {}
    let manifest=base.appendingPathComponent("cache.json")
    var cache=SessionSync.Cache(file:manifest)
    func sync()throws->SessionSync.Report {try SessionSync.run(from:a,to:e,backup:archive,cache:cache){true}}
    do {_=try SessionSync.run(from:a,to:e,backup:archive){false};fatalError("ignored cancellation")} catch {}
    let busy=try SessionSync.locked(a,id){try sync()}
    precondition(busy.waiting==[id] && busy.failed==0 && busy.added==0)
    let jobs=RetryQueue(defaults:nil)
    let route=RetryRoute(profile:"B",toMain:true,fast:true)
    jobs.record(route,busy.waiting)
    precondition(jobs.jobs[route]?.ids==[id])
    let first=try SessionSync.run(from:a,to:e,backup:archive,cache:cache,only:busy.waiting){true}
    jobs.record(route,first.waiting)
    precondition(jobs.jobs.isEmpty)
    guard first.added==1,!first.incomplete else {throw Notice(first.detail)}
    let dest=URL(fileURLWithPath:try SessionSync.catalog(e)[id]!)
    precondition(dest.standardizedFileURL.path.hasPrefix(e.standardizedFileURL.path+"/") && fm.contentsEqual(atPath:src.path,andPath:dest.path))
    cache=SessionSync.Cache(file:manifest)
    let second=try SessionSync.locked(a,id){try sync()}
    precondition(!second.incomplete && second.added==0 && second.extended==0 && second.skipped==1)
    let orig=try Data(contentsOf:src)
    let extra=Data((String(decoding:orig,as:UTF8.self).split(separator:"\n").last!+"\n").utf8)
    try (orig+extra).write(to:src)
    let update=try sync()
    precondition(update.extended==1 && fm.contentsEqual(atPath:src.path,andPath:dest.path))
    try (orig+Data("conflict\n".utf8)).write(to:src)
    let clash=try sync()
    let preserved=try Data(contentsOf:dest)
    precondition(clash.conflicts==1 && preserved==orig+extra)
    try orig.write(to:src);try orig.write(to:dest)
    print("isolated sync: cancelled, locked, imported, reindexed, repeated, extended, conflict preserved")
}
