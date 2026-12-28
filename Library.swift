import Foundation
import SQLite3

struct Profile:Codable {
    let id:String
    var name:String
    var hidden=false
    var home:URL { id=="A" ? primary : root.appendingPathComponent("Home-"+id) }
    var shared:Bool {id=="A" || Library.linked(home)}
    static var all:[Profile] {
        get {
            if let data=prefs.data(forKey:"profiles2"),let list=try? JSONDecoder().decode([Profile].self,from:data),
               list.contains(where:{$0.id=="A"}),list.allSatisfy({$0.id=="A" || $0.id=="B" || UUID(uuidString:$0.id) != nil}) {return list}
            return [Profile(id:"A",name:"账号 A"),Profile(id:"B",name:"账号 B")]
        }
        set {prefs.set(try? JSONEncoder().encode(newValue),forKey:"profiles2")}
    }
    static var visible:[Profile] {all.filter{!$0.hidden}}
}
let primary=fm.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
struct Notice:LocalizedError {
    let message:String
    init(_ s:String){message=s}
    var errorDescription:String? {message}
}
enum Library {
    static let databases=["state_5.sqlite","thread_history_1.sqlite","turn_metadata_1.sqlite"]
    static let paths=databases+["sessions","thread-writer-locks","session_index.jsonl"]
    static let backups=root.appendingPathComponent("Backups")
    static func mkdir(_ dir:URL)throws {
        try fm.createDirectory(at:dir,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        guard dir.resolvingSymlinksInPath().path==dir.standardizedFileURL.path else {throw Notice("目录包含链接，已停止。")}
    }
    static func linked(_ home:URL,source:URL=primary)->Bool {
        paths.allSatisfy{ (try? fm.destinationOfSymbolicLink(atPath:home.appendingPathComponent($0).path))==source.appendingPathComponent($0).path }
    }
    static func check(_ db:URL,_ sql:String)throws {
        // A departing client may remove WAL sidecars between open and prepare.
        // Reopen only the read-only check, never repeat backup or link changes.
        var recover=false
        var delay=0.1
        while true {
            do {
                guard try LocalThread.query(db,sql,allowWALRecovery:recover)==[["0"]] else {throw Notice("环境已有独立数据或远程控制登记，不能直接合并。原数据保留。")}
                return
            } catch let error as HistoryReadError where error.retryable && delay <= 0.8 {
                // SQLite may need to recreate -wal/-shm. Never create a missing database.
                if error.code & 0xff == SQLITE_CANTOPEN {recover=true}
                Thread.sleep(forTimeInterval:delay)
                delay *= 2
            }
        }
    }
    static func snapshot(_ src:URL,_ dst:URL)throws {
        var input:OpaquePointer?,output:OpaquePointer?
        defer {sqlite3_close(input);sqlite3_close(output)}
        guard sqlite3_open_v2(src.path,&input,SQLITE_OPEN_READONLY,nil)==SQLITE_OK,
              sqlite3_open_v2(dst.path,&output,SQLITE_OPEN_READWRITE|SQLITE_OPEN_CREATE,nil)==SQLITE_OK,
              let b=sqlite3_backup_init(output,"main",input,"main") else {throw Notice("无法打开历史备份。")}
        let code=sqlite3_backup_step(b,-1)
        let result=sqlite3_backup_finish(b)
        sqlite3_exec(output,"PRAGMA journal_mode=DELETE",nil,nil,nil)
        sqlite3_close(output);output=nil
        guard code==SQLITE_DONE,result==SQLITE_OK,try LocalThread.query(dst,"PRAGMA quick_check")==[["ok"]] else {throw Notice("历史备份校验失败，未启用共享。")}
    }
    static func backup(source:URL=primary,folder:URL=backups)throws->URL {
        let dir=folder.appendingPathComponent("History-"+UUID().uuidString)
        try mkdir(dir)
        for name in databases {try snapshot(source.appendingPathComponent(name),dir.appendingPathComponent(name))}
        for name in ["sessions","session_index.jsonl","archived_sessions"] where fm.fileExists(atPath:source.appendingPathComponent(name).path) {
            try fm.copyItem(at:source.appendingPathComponent(name),to:dir.appendingPathComponent(name))
        }
        try Data("ok".utf8).write(to:dir.appendingPathComponent("COMPLETE"))
        return dir
    }
    static func validate(_ home:URL,source:URL=primary)throws {
        guard linked(home,source:source),paths.allSatisfy({fm.fileExists(atPath:home.appendingPathComponent($0).path)}) else {throw Notice("历史链接不完整，请检查备份和客户端版本。")}
        try check(source.appendingPathComponent("state_5.sqlite"),"SELECT COUNT(*) FROM remote_control_enrollments")
        for dir in [source,home] {
            let files=try fm.contentsOfDirectory(atPath:dir.path)
            guard !files.contains(where:{($0.hasPrefix("state_") || $0.hasPrefix("thread_history_") || $0.hasPrefix("turn_metadata_")) && $0.hasSuffix(".sqlite") && !databases.contains($0)}) else {throw Notice("Codex 的数据库版本已更改，请先检查兼容性。")}
        }
    }
    static func connect(_ home:URL,source:URL=primary,folder:URL=backups,allowed:()->Bool)throws {
        guard source != home,allowed() else {throw Notice("请先退出所有客户端。")}
        try mkdir(home)
        if linked(home,source:source) {try validate(home,source:source);return}
        let existing=try fm.contentsOfDirectory(atPath:home.path)
        let state=home.appendingPathComponent("state_5.sqlite")
        let old=existing.filter{["state_5.sqlite","state_5.sqlite-wal","state_5.sqlite-shm"].contains($0)}
        guard !existing.contains(where:{paths.dropFirst().contains($0) || $0.hasPrefix("archived_sessions") || $0.hasPrefix("thread_history_") || $0.hasPrefix("turn_metadata_") || ($0.hasPrefix("state_") && !old.contains($0))}),
              old.allSatisfy({(try? fm.destinationOfSymbolicLink(atPath:home.appendingPathComponent($0).path))==nil}),
              old.isEmpty || old.contains("state_5.sqlite") else {throw Notice("当前环境存在自己的历史文件，不会覆盖。")}
        if !old.isEmpty {try check(state,"SELECT (SELECT count(*) FROM threads)+(SELECT count(*) FROM projects)+(SELECT count(*) FROM remote_control_enrollments)")}
        try check(source.appendingPathComponent("state_5.sqlite"),"SELECT count(*) FROM remote_control_enrollments")
        let save=try backup(source:source,folder:folder)
        let original=save.appendingPathComponent(home.lastPathComponent)
        try mkdir(original)
        guard allowed() else {throw Notice("客户端重新启动了，已暂停共享。")}
        var moved=[String](),made=[String]()
        do {
            for name in ["state_5.sqlite","state_5.sqlite-wal","state_5.sqlite-shm"] where fm.fileExists(atPath:home.appendingPathComponent(name).path) {
                try fm.moveItem(at:home.appendingPathComponent(name),to:original.appendingPathComponent(name));moved.append(name)
            }
            for name in paths {
                try fm.createSymbolicLink(at:home.appendingPathComponent(name),withDestinationURL:source.appendingPathComponent(name));made.append(name)
            }
            try validate(home,source:source)
            try original.path.write(to:home.appendingPathComponent(".companion-shared"),atomically:true,encoding:.utf8)
        } catch {
            for name in made.reversed() {try? fm.moveItem(at:home.appendingPathComponent(name),to:save.appendingPathComponent("unused-"+name))}
            for name in moved {try? fm.moveItem(at:original.appendingPathComponent(name),to:home.appendingPathComponent(name))}
            throw error
        }
    }
}
extension Library {
    // A client can replace the index symlink during an atomic rewrite.
    // Permit detaching only. Never treat this as a healthy shared library.
    static func hasLocalIndex(_ home:URL,source:URL=primary)->Bool {
        let index="session_index.jsonl"
        guard (try? fm.attributesOfItem(atPath:home.appendingPathComponent(index).path)[.type]) as? FileAttributeType == .typeRegular,
              fm.fileExists(atPath:home.appendingPathComponent(".companion-shared").path) else {return false}
        return paths.filter{$0 != index}.allSatisfy {
            (try? fm.destinationOfSymbolicLink(atPath:home.appendingPathComponent($0).path))==source.appendingPathComponent($0).path
        }
    }
    static func disconnect(_ home:URL,source:URL=primary,folder:URL=backups)throws {
        let marker=home.appendingPathComponent(".companion-shared")
        let original=URL(fileURLWithPath:try String(contentsOf:marker,encoding:.utf8))
        let preserveIndex=hasLocalIndex(home,source:source)
        guard linked(home,source:source) || preserveIndex,original.resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent().path==folder.path,
              original.lastPathComponent==home.lastPathComponent else {throw Notice("无法验证原始备份，保留现状。")}
        let restore=try fm.contentsOfDirectory(atPath:original.path)
        guard restore.allSatisfy({["state_5.sqlite","state_5.sqlite-wal","state_5.sqlite-shm"].contains($0)}),
              !databases.contains(where:{n in ["-wal","-shm"].contains(where:{fm.fileExists(atPath:home.appendingPathComponent(n+$0).path)})})
        else {throw Notice("检测到未合并的数据库文件，请先检查历史目录。")}
        let stage=preserveIndex ? folder.appendingPathComponent("Index-"+home.lastPathComponent+"-"+UUID().uuidString)
                                : home.appendingPathComponent(".detach-"+UUID().uuidString)
        try mkdir(stage)
        var removed=[String](),copied=[String]()
        do {
            for path in paths+[".companion-shared"] {
                try fm.moveItem(at:home.appendingPathComponent(path),to:stage.appendingPathComponent(path))
                removed.append(path)
            }
            for file in restore {
                try fm.copyItem(at:original.appendingPathComponent(file),to:home.appendingPathComponent(file));copied.append(file)
            }
        }catch {
            for file in copied {try? fm.moveItem(at:home.appendingPathComponent(file),to:stage.appendingPathComponent("failed-"+file))}
            for file in removed {try? fm.moveItem(at:stage.appendingPathComponent(file),to:home.appendingPathComponent(file))}
            throw error
        }
        for file in removed where !(preserveIndex && file=="session_index.jsonl") {try? fm.removeItem(at:stage.appendingPathComponent(file))}
        if !preserveIndex {try? fm.removeItem(at:stage)}
    }
}
