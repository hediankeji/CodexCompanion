import Foundation
import SQLite3

// Project catalog and desktop preferences are separate. Owner and local host
// keys are resolved in each environment, never copied between accounts.
private typealias Object = [String:Any]
private let sidebar = "unified-sidebar-project-order-v1"
private let expanded = "sidebar-project-list-expanded-v1"
private let chatFilter = "sidebar-project-filters:chatgpt"
private let codeFilter = "sidebar-project-filters:codex"
private let ownerKeys = [sidebar,expanded,chatFilter,codeFilter]
private let mapping = "app-server-project-id-by-legacy-project-id-by-host"
private let projects = "local-projects", order = "project-order"
private let links = "thread-project-assignments", hosts = "thread-project-membership-host-ids"
private let ungrouped = "projectless-thread-ids"
private let keys = [projects,order,links,hosts,mapping,ungrouped,"pinned-project-ids","project-appearances","sidebar-project-thread-orders"]
private let dbName = ".codex-global-state.sqlite"
private func unique(_ input:[String])->[String] {
    var found=Set<String>()
    return input.filter{found.insert($0).inserted}
}
private func encoded(_ value:Any)throws->String {
    String(decoding:try JSONSerialization.data(withJSONObject:value,options:[.sortedKeys,.fragmentsAllowed]),as:UTF8.self)
}
private final class Store {
    var db:OpaquePointer?
    let home:URL
    var scope:String?
    var host:String {"local:"+home.path}
    init(_ folder:URL,write:Bool)throws {
        home=folder
        let file=folder.appendingPathComponent(dbName)
        guard file.resolvingSymlinksInPath().path==file.path,
              sqlite3_open_v2(file.path,&db,write ? SQLITE_OPEN_READWRITE : SQLITE_OPEN_READONLY,nil)==SQLITE_OK else {throw Notice("无法打开项目设置库。")}
        sqlite3_busy_timeout(db,2000)
        try execute(write ? "BEGIN IMMEDIATE":"BEGIN")
        if let owner=try read("electron-renderer-content-owner") as? String,owner.count==64,owner.allSatisfy({$0.isHexDigit}) {
            scope="electron-owner-atoms:"+owner
        }
    }
    deinit {sqlite3_close(db)}
    @discardableResult func execute(_ sql:String,_ args:[String]=[]) throws->String? {
        var st:OpaquePointer?
        defer{sqlite3_finalize(st)}
        guard sqlite3_prepare_v2(db,sql,-1,&st,nil)==SQLITE_OK else {throw Notice("项目设置格式不兼容。")}
        for (i,s) in args.enumerated(){
            guard sqlite3_bind_text(st,Int32(i+1),s,-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self))==SQLITE_OK else {throw Notice("设置参数无效。")}
        }
        switch sqlite3_step(st) {
        case SQLITE_DONE:return nil
        case SQLITE_ROW:return sqlite3_column_text(st,0).map{String(cString:$0)}
        default:throw Notice("项目设置正被占用或无法写入。")
        }
    }
    func read(_ key:String,_ group:String="global")throws->Any? {
        guard let s=try execute("SELECT value FROM settings WHERE scope=? AND key=?",[group,key]) else{return nil}
        return try JSONSerialization.jsonObject(with:Data(s.utf8),options:.fragmentsAllowed)
    }
    func load()throws->Object {
        var obj=Object()
        for k in keys {
            if let val=try read(k) {
                let array=[order,ungrouped,"pinned-project-ids"].contains(k)
                guard array ? val is [String] : val is Object else {throw Notice("项目字段格式变化，已保留原设置。")}
                obj[k]=val
            }
        }
        if let scope {
            for key in ownerKeys {obj[key]=try read(key,scope)}
            if let val=obj[sidebar],!(val is [String]) {throw Notice("侧栏排序格式不兼容。")}
        }
        return obj
    }
    func save(_ obj:Object,_ before:Object)throws {
        for k in keys+ownerKeys {
            let group = ownerKeys.contains(k) ? scope : "global"
            guard let group else{continue}
            if let val=obj[k] {
                let s=try encoded(val)
                if let old=before[k],try encoded(old)==s {continue}
                try execute("INSERT INTO settings(scope,key,value) VALUES(?,?,?) ON CONFLICT(scope,key) DO UPDATE SET value=excluded.value",[group,k,s])
            } else if before[k] != nil {
                try execute("DELETE FROM settings WHERE scope=? AND key=?",[group,k])
            }
        }
        guard try execute("PRAGMA quick_check")=="ok" else {throw Notice("设置校验失败。")}
        try execute("COMMIT")
    }
}

enum ProjectSync {
    struct NativeProject {
        let id:String,name:String,paths:[String]
        var roots:Set<String> {Set(paths.map{URL(fileURLWithPath:$0).standardizedFileURL.path})}
        init(_ row:[String:Any])throws {
            guard let id=row["id"] as? String,!id.isEmpty,
                  let name=row["name"] as? String,!name.isEmpty,
                  let roots=row["roots"] as? [[String:String]],!roots.isEmpty,
                  roots.allSatisfy({$0["path"]?.hasPrefix("/")==true})
            else {throw Notice("官方项目记录格式发生变化。")}
            self.id=id;self.name=name;paths=roots.compactMap{$0["path"]}
        }
    }
    static func catalog(_ home:URL,allowed:()->Bool)throws->[NativeProject] {
        var result=[NativeProject](),cursor:String?,seen=Set<String>()
        repeat {
            guard allowed(),let page=Quota.request(home,method:"project/list",cursor:cursor),
                  let rows=page["data"] as? [Object] else {throw Notice("无法读取官方项目列表，请确认客户端已初始化。")}
            result += try rows.map(NativeProject.init)
            cursor=page["nextCursor"] as? String
            if let cursor,!seen.insert(cursor).inserted {throw Notice("官方项目分页异常。")}
        } while cursor != nil
        return result
    }
    // The desktop's legacy IDs are idempotency keys. App-server IDs are local
    // to the destination and must be obtained there, even for identical paths.
    static func synchronize(_ source:URL,into dest:URL,backup:URL=Library.backups,allowed:()->Bool)throws->(Int,Int,Int) {
        guard source != dest,allowed() else {throw Notice("目标窗口已变化。")}
        for home in [source,dest] {
            let file=home.appendingPathComponent("state_5.sqlite")
            guard file.resolvingSymlinksInPath().path==file.path,fm.fileExists(atPath:file.path)
            else {throw Notice("需要已经初始化的独立项目库。")}
        }
        let incoming=try catalog(source,allowed:allowed)
        var actual=try catalog(dest,allowed:allowed)
        let src=try Store(source,write:false).load()
        let dst=try Store(dest,write:false).load()
        let records=src[projects] as? [String:Object] ?? [:]
        let existing=dst[projects] as? [String:Object] ?? [:]
        let excluded=Set(dst[ungrouped] as? [String] ?? [])
        let sourceLinks=src[links] as? [String:Object] ?? [:]
        let targetLinks=dst[links] as? [String:Object] ?? [:]
        let localHosts=src[hosts] as? [String:String] ?? [:]
        let targetHosts=dst[hosts] as? [String:String] ?? [:]
        let file=dest.appendingPathComponent("state_5.sqlite")
        let eligible=Set(try LocalThread.query(file,"SELECT id FROM threads WHERE project_id IS NULL AND archived=0").map{$0[0]})
        let sourceDB=source.appendingPathComponent("state_5.sqlite")
        let membership=try LocalThread.query(sourceDB,"SELECT id,project_id FROM threads WHERE project_id IS NOT NULL AND archived=0")
        func legacy(_ project:NativeProject,_ records:[String:Object])->String? {
            records.first{row in
                guard let paths=row.value["rootPaths"] as? [String],paths.allSatisfy({$0.hasPrefix("/")}) else{return false}
                return Set(paths.map{URL(fileURLWithPath:$0).standardizedFileURL.path})==project.roots
            }?.key
        }
        var imported=0
        for project in incoming where !actual.contains(where:{$0.roots==project.roots}) {
            guard allowed() else {throw Notice("目标窗口已变化。")}
            let from=legacy(project,records),to=legacy(project,existing)
            let key=to ?? from ?? "companion-"+project.id
            var ids=Set(membership.filter{$0[1]==project.id}.map{$0[0]})
            if let from {
                for (tid,link) in sourceLinks where link["projectKind"] as? String=="local" && link["projectId"] as? String==from {
                    ids.insert(tid)
                }
            }
            let threads=ids.filter { tid in
                guard eligible.contains(tid),!excluded.contains(tid),UUID(uuidString:tid) != nil,
                      (localHosts[tid] ?? "local")=="local",(targetHosts[tid] ?? "local")=="local" else{return false}
                guard let link=targetLinks[tid] else{return true}
                return to != nil && link["projectKind"] as? String=="local" && link["projectId"] as? String==to
            }
            if imported==0 {
                try Library.mkdir(backup)
                try Library.snapshot(file,backup.appendingPathComponent("BeforeProjects-"+UUID().uuidString+".sqlite"))
            }
            let params:Object=["name":project.name,"roots":project.paths.map{["path":$0]},
                               "threads":threads.sorted(),"idempotencyKey":key]
            guard allowed(),let row=Quota.request(dest,method:"project/import",project:params)?["project"] as? Object,
                  let added=try? NativeProject(row),added.roots==project.roots else {
                throw Notice("官方客户端未确认导入「"+project.name+"」，可稍后重试。")
            }
            actual.append(added);imported+=1
        }
        if imported>0 {actual=try catalog(dest,allowed:allowed)}
        var ids=[Set<String>:String]()
        for project in actual where ids[project.roots]==nil {ids[project.roots]=project.id}
        guard incoming.allSatisfy({ids[$0.roots] != nil}) else {throw Notice("官方项目列表回读不完整，请稍后重试。")}
        _=try merge([source],into:dest,backup:backup,showLocal:true,native:ids,allowed:allowed)
        let count=try LocalThread.query(file,"SELECT COUNT(*) FROM threads JOIN projects ON threads.project_id=projects.id WHERE threads.archived=0")
        return (actual.count,Int(count.first?.first ?? "") ?? 0,imported)
    }

    static func merge(_ source:[URL],into dest:URL,backup:URL=Library.backups,showLocal:Bool=false,native:[Set<String>:String]?=nil,allowed:()->Bool)throws->(Int,Int) {
        guard allowed() else {throw Notice("目标窗口状态已变化。")}
        guard fm.fileExists(atPath:dest.appendingPathComponent(dbName).path) else{return (0,0)}
        let out=try Store(dest,write:true)
        let before=try out.load()
        var data=before
        var local=data[projects] as? [String:Object] ?? [:]
        var assignments=data[links] as? [String:Object] ?? [:]
        if local.count != (data[projects] as? Object ?? [:]).count || assignments.count != (data[links] as? Object ?? [:]).count {throw Notice("项目结构不兼容。")}
        var membership=data[hosts] as? Object ?? [:]
        let excluded=Set(data[ungrouped] as? [String] ?? [])
        var maps=data[mapping] as? Object ?? [:]
        var destMap=maps[out.host] as? [String:String] ?? [:]
        var layout=data[sidebar] as? [String] ?? []
        var sequence=data[order] as? [String] ?? []
        for url in source where url != dest && fm.fileExists(atPath:url.appendingPathComponent(dbName).path) {
            let input=try Store(url,write:false)
            let src=try input.load()
            let records=src[projects] as? [String:Object] ?? [:]
            let aliases=(src[mapping] as? Object)?[input.host] as? [String:String] ?? [:]
            var ids=[String:String]()
            for (id,p) in records {
                guard p["id"] as? String==id,let paths=p["rootPaths"] as? [String],!paths.isEmpty,paths.allSatisfy({$0.hasPrefix("/")}) else{continue}
                let normalized=Set(paths.map{URL(fileURLWithPath:$0).standardizedFileURL.path})
                if let native,native[normalized]==nil {continue}
                let same=local.first{ entry in
                    Set((entry.value["rootPaths"] as? [String] ?? []).map{URL(fileURLWithPath:$0).standardizedFileURL.path})==normalized
                }?.key
                if same==nil && local[id] != nil {continue}
                let destID=same ?? id
                ids[id]=destID
                if same==nil {
                    local[id]=p.filter{["id","name","rootPaths","createdAt","updatedAt"].contains($0.key)}
                } else if destID==id,let newer=p["updatedAt"] as? Double,let older=local[id]?["updatedAt"] as? Double,newer>older,let name=p["name"] as? String {
                    local[id]?["name"]=name;local[id]?["updatedAt"]=newer
                }
                if let appID=native?[normalized] {destMap[destID]=appID}
                else if destMap[destID]==nil,let appID=aliases[id] {destMap[destID]=appID}
            }
            guard !ids.isEmpty else{continue}
            let incoming=(src[order] as? [String] ?? []).compactMap{ids[$0]}
            sequence=unique(sequence+incoming+ids.values.sorted())
            let prefix="codex:project:"
            let extra=(src[sidebar] as? [String] ?? []).compactMap{key -> String? in
                guard key.hasPrefix(prefix),let id=ids[String(key.dropFirst(prefix.count))] else{return nil}
                return prefix+id
            }
            layout=unique(layout+extra+incoming.map{prefix+$0})
            let sourceHosts=src[hosts] as? [String:String] ?? [:]
            for (tid,record) in src[links] as? [String:Object] ?? [:] {
                guard assignments[tid]==nil,!excluded.contains(tid),record["projectKind"] as? String=="local",
                      let from=record["projectId"] as? String,let to=ids[from],
                      (sourceHosts[tid] ?? "local")=="local",(membership[tid] as? String ?? "local")=="local" else{continue}
                assignments[tid]=["projectKind":"local","projectId":to];membership[tid]="local"
            }
            let pins=(src["pinned-project-ids"] as? [String] ?? []).compactMap{ids[$0]}
            if !pins.isEmpty {data["pinned-project-ids"]=unique((data["pinned-project-ids"] as? [String] ?? [])+pins)}
            for k in ["project-appearances","sidebar-project-thread-orders"] {
                var old=data[k] as? Object ?? [:]
                for (id,value) in src[k] as? Object ?? [:] {
                    if let target=ids[id],old[target]==nil {old[target]=value}
                }
                if !old.isEmpty {data[k]=old}
            }
        }
        if !local.isEmpty {
            data[projects]=local;data[order]=sequence
            if !destMap.isEmpty {maps[out.host]=destMap;data[mapping]=maps}
            if !assignments.isEmpty {data[links]=assignments;data[hosts]=membership}
            if showLocal, out.scope != nil {
                // The desktop defaults to showing only the current view's project source.
                // Retain the destination's cloud preference and any additional fields.
                for key in [chatFilter,codeFilter] {
                    let existing=data[key]
                    guard existing == nil || existing is NSNull || existing is Object else {
                        throw Notice("项目筛选设置格式变化，已保留原设置。")
                    }
                    var filter=existing as? Object ?? [:]
                    filter["codex"]=true
                    if filter["chatgpt"] == nil {filter["chatgpt"]=(key==chatFilter)}
                    data[key]=filter
                }
                sequence=unique(sequence+local.keys.sorted())
                layout=unique(layout+sequence.filter{local[$0] != nil}.map{"codex:project:"+$0})
                data[order]=sequence
                data[expanded]=true
            }
            if out.scope != nil && !layout.isEmpty {data[sidebar]=layout;if data[expanded]==nil {data[expanded]=true}}
        }
        if try encoded(data) != encoded(before) {
            try Library.mkdir(backup)
            let save=backup.appendingPathComponent("Projects-"+UUID().uuidString+".json")
            try Data(try encoded(["target":dest.lastPathComponent,"before":before,"after":data]).utf8).write(to:save,options:.atomic)
            guard allowed() else{throw Notice("目标窗口已变化，已取消写入。")}
            try out.save(data,before)
        }
        return (local.count,assignments.count)
    }
}
extension ProjectSync {
    static func sources(for target:Profile)->[URL] {
        Profile.visible.filter{$0.shared && $0.id != target.id}.map{$0.home}
    }
    #if !DISTRIBUTION
    static func fixture()throws {
        let tmp=fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Library.mkdir(tmp)
        defer{try? fm.removeItem(at:tmp)}
        let a=tmp.appendingPathComponent("A"),b=tmp.appendingPathComponent("B")
        let archive=tmp.appendingPathComponent("Backups")
        for home in [a,b] {
            try Library.mkdir(home)
            var db:OpaquePointer?
            guard sqlite3_open(home.appendingPathComponent(dbName).path,&db)==SQLITE_OK else {throw Notice("fixture")}
            let owner=String(repeating:home==a ? "a":"b",count:64)
            let sql="CREATE TABLE settings(scope TEXT,key TEXT,value TEXT, PRIMARY KEY(scope,key));INSERT INTO settings VALUES('global','electron-renderer-content-owner','\""+owner+"\"'),('global','other','true')"
            guard sqlite3_exec(db,sql,nil,nil,nil)==SQLITE_OK else{throw Notice("fixture")}
            sqlite3_close(db)
            let store=try Store(home,write:true)
            let id=home==a ? "one":"two"
            var data:Object=[projects:[id:["id":id,"rootPaths":["/demo/"+id],"name":id]],order:[id],links:[id:["projectKind":"local","projectId":id]],mapping:[store.host:[id:"app-"+id]],sidebar:["codex:project:"+id]]
            if home==b {
                data[codeFilter]=["codex":false,"chatgpt":true,"extra":true]
                data[expanded]=false
            }
            try store.save(data,[:])
        }
        var checks=0
        do {_=try merge([a],into:b,backup:archive,showLocal:true){checks+=1;return checks==1};fatalError("guard failed")}catch{}
        let rollback=try Store(b,write:false).load()
        precondition((rollback[projects] as? Object)?.count==1)
        precondition(rollback[chatFilter]==nil && rollback[expanded] as? Bool == false)
        for (src,dst) in [(a,b),(b,a),(a,b)] {
            let counts=try merge([src],into:dst,backup:archive,showLocal:dst==b){true}
            precondition(counts==(2,2))
            let reader=try Store(dst,write:false)
            let data=try reader.load()
            let maps=data[mapping] as! [String:[String:String]]
            precondition(maps.count==1 && maps[reader.host]?.count==2 && (data[sidebar] as? [String])?.count==2)
            if dst==b {
                precondition(data[chatFilter] as? [String:Bool] == ["codex":true,"chatgpt":true])
                precondition(data[codeFilter] as? [String:Bool] == ["codex":true,"chatgpt":true,"extra":true])
                precondition(data[expanded] as? Bool == true)
            } else {
                precondition(data[codeFilter]==nil && data[chatFilter]==nil)
            }
            let other=try reader.read("other") as? Bool
            precondition(other==true)
        }
        let backups=try fm.contentsOfDirectory(atPath:archive.path)
        precondition(backups.count==3) // one cancelled attempt and two successful writes
        print("project filters, project merge, rollback, host remapping and idempotence passed")
        // The legacy settings already contain both projects. The real target
        // catalog is empty and must acquire its own ID exactly once.
        let args:Object=["name":"one","roots":[["path":"/demo/one"]],"idempotencyKey":"one"]
        guard let original=Quota.request(a,method:"project/import",project:args)?["project"] as? Object,
              let originID=original["id"] as? String,
              Quota.request(b,method:"project/list") != nil else{throw Notice("project fixture init")}
        let created=try synchronize(a,into:b,backup:archive){true}
        let again=try synchronize(a,into:b,backup:archive){true}
        precondition(created==(1,0,1) && again==(1,0,0))
        let confirmed=try catalog(b){true}
        let actual=try Store(b,write:false).load()[mapping] as? [String:[String:String]]
        precondition(confirmed.count==1 && confirmed[0].id != originID)
        precondition(actual?["local:"+b.path]?["one"]==confirmed[0].id)
        print("verified CLI import, target-local mapping, readback and repeat sync")
    }
    #endif
}
