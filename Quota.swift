import Foundation
enum Quota {
    static func format(_ limits:[String:Any],at time:Date=Date())->String? {
        let date=DateFormatter()
        date.dateFormat="MM/dd HH:mm"
        let segments=["primary","secondary"].compactMap{ key -> String? in
            guard let window=limits[key] as? [String:Any],let used=window["usedPercent"] as? NSNumber else {return nil}
            let mins=(window["windowDurationMins"] as? NSNumber)?.intValue ?? 0
            let name=mins==10080 ? "周" : mins==0 ? (key=="primary" ? "主" : "次") : mins%60==0 ? "\(mins/60)h" : "\(mins)分"
            let time=(window["resetsAt"] as? NSNumber).map{date.string(from:Date(timeIntervalSince1970:$0.doubleValue))+" 重置"} ?? ""
            return "\(name) 剩余 \(max(0,100-used.intValue))% "+time
        }
        return segments.isEmpty ? nil : segments.joined(separator:"   ")+"   · "+date.string(from:time)
    }
    static func read(_ home:URL)->Reading? {
        guard let limits=request(home,method:"account/rateLimits/read")?["rateLimits"] as? [String:Any] else{return nil}
        return Reading(limits)
    }
    static func indexThread(_ home:URL,id:String)->Bool {
        guard UUID(uuidString:id) != nil,
              let data=request(home,method:"thread/read",thread:id)?["thread"] as? [String:Any] else{return false}
        return data["id"] as? String==id
    }
    static func reindex(_ home:URL,allowed:()->Bool)->Bool {
        var cursor:String?
        var seen=Set<String>()
        repeat {
            guard allowed(),let result=request(home,method:"thread/list",cursor:cursor),result["data"] is [Any] else{return false}
            cursor=result["nextCursor"] as? String
            if let cursor,!seen.insert(cursor).inserted {return false}
        } while cursor != nil
        return true
    }
    static func request(_ home:URL,method:String,cursor:String?=nil,thread:String?=nil,project:[String:Any]?=nil)->[String:Any]? {
        guard ["account/rateLimits/read","accountSession/list","thread/list","thread/read","project/list","project/import"].contains(method) else{return nil}
        if method=="project/import" && project==nil {return nil}
        let p=Process(),input=Pipe(),output=Pipe()
        let app=client
        guard Bundle(url:app)?.bundleIdentifier==bundle,
              let cli=["Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex","Contents/Resources/codex"].map({app.appendingPathComponent($0)}).first(where:{fm.isExecutableFile(atPath:$0.path)}) else{return nil}
        p.executableURL=cli
        p.environment=["HOME":fm.homeDirectoryForCurrentUser.path,"CODEX_HOME":home.path,"PATH":"/usr/bin:/bin:/usr/sbin:/sbin"]
        for key in ["HTTPS_PROXY","HTTP_PROXY","ALL_PROXY","https_proxy","http_proxy","all_proxy","NO_PROXY","no_proxy"] {
            if let val=ProcessInfo.processInfo.environment[key] {p.environment?[key]=val}
        }
        p.currentDirectoryURL=home
        p.arguments=["app-server","--listen","stdio://"]
        p.standardInput=input;p.standardOutput=output;p.standardError=FileHandle.nullDevice
        do {try p.run()} catch {return nil}
        var params=[String:Any]()
        if method=="project/list" {
            params=["limit":100];params["cursor"]=cursor
        }
        if method=="project/import",let project {params=project}
        if method=="thread/list" {
            params=["limit":100,"useStateDbOnly":false]
            params["cursor"]=cursor
        }
        if method=="thread/read",let thread {params=["threadId":thread,"includeTurns":false]}
        let args=String(decoding:(try? JSONSerialization.data(withJSONObject:params)) ?? Data(),as:UTF8.self)
        let deadline=ProcessInfo.processInfo.systemUptime+(method=="thread/list" ? 60:18)
        let reader=output.fileHandleForReading
        defer {
            try? input.fileHandleForWriting.close()
            DispatchQueue.global().asyncAfter(deadline:.now()+2){ if p.isRunning {p.terminate()} }
        }
        var data=Data()
        for (id,line) in [
            #"{"id":1,"method":"initialize","params":{"clientInfo":{"name":"local_companion","version":"2.5.3"},"capabilities":{"experimentalApi":true}}}"#,
            #"{"method":"initialized","params":{}}"#+"\n"+#"{"id":2,"method":"\#(method)","params":\#(args)}"#
        ].enumerated(){
            do {try input.fileHandleForWriting.write(contentsOf:Data((line+"\n").utf8))}catch{return nil}
            while data.count < (method=="thread/list" ? 16000000:2000000) {
                if let end=data.firstIndex(of:10) {
                    let part=Data(data[..<end]);data.removeSubrange(...end)
                    guard let r=try? JSONSerialization.jsonObject(with:part) as? [String:Any],r["id"] as? Int==id+1 else {continue}
                    guard let result=r["result"] as? [String:Any] else{return nil}
                    if id==1 {return result}
                    break
                }
                var fd=pollfd(fd:reader.fileDescriptor,events:Int16(POLLIN),revents:0)
                let ms=Int32((deadline-ProcessInfo.processInfo.systemUptime)*1000)
                guard ms>0,poll(&fd,1,ms)>0 else{return nil}
                let chunk=reader.availableData
                guard !chunk.isEmpty else {return nil}
                data.append(chunk)
            }
        }
        return nil
    }
}
extension Quota {
    // An unverified local snapshot is shown separately, never cached against a profile.
    static func recent(_ home:URL,since start:Date)->String? {
        let dir=home.appendingPathComponent("sessions").resolvingSymlinksInPath()
        guard let files=fm.enumerator(at:dir,includingPropertiesForKeys:[.contentModificationDateKey,.isRegularFileKey,.isSymbolicLinkKey]) else{return nil}
        var candidates=[(URL,Date)]()
        for case let file as URL in files where file.pathExtension=="jsonl" {
            guard let attr=try? file.resourceValues(forKeys:[.contentModificationDateKey,.isRegularFileKey,.isSymbolicLinkKey]),attr.isRegularFile==true,attr.isSymbolicLink==false,let t=attr.contentModificationDate,t>=start else{continue}
            candidates.append((file,t))
        }
        let parser=ISO8601DateFormatter()
        parser.formatOptions=[.withInternetDateTime,.withFractionalSeconds]
        for (file,_) in candidates.sorted(by:{$0.1>$1.1}).prefix(4) {
            guard let f=try? FileHandle(forReadingFrom:file) else{continue}
            defer{try? f.close()}
            guard let n=try? f.seekToEnd() else{continue}
            try? f.seek(toOffset:n-min(n,4194304))
            guard let tail=try? f.read(upToCount:4194304) else{continue}
            for line in tail.split(separator:10).reversed() where line.range(of:Data("\"rate_limits\"".utf8)) != nil {
                guard let o=try? JSONSerialization.jsonObject(with:line) as? [String:Any],o["type"] as? String=="event_msg",
                      let event=o["payload"] as? [String:Any],event["type"] as? String=="token_count",
                      let stamp=o["timestamp"] as? String,let time=parser.date(from:stamp),time>=start,time<=Date(),
                      let rates=event["rate_limits"] as? [String:Any],rates["limit_id"] as? String=="codex" else{continue}
                var mapped=[String:Any]()
                for key in ["primary","secondary"] {
                    guard let w=rates[key] as? [String:Any],let percent=w["used_percent"] as? NSNumber else{continue}
                    var entry:[String:Any]=["usedPercent":percent]
                    entry["resetsAt"]=w["resets_at"];entry["windowDurationMins"]=w["window_minutes"]
                    mapped[key]=entry
                }
                if let result=format(mapped,at:time) {return result}
            }
        }
        return nil
    }
}
