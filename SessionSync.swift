import AppKit

// Keep each client's database private. Import only local interactive rollouts,
// letting the installed app-server rebuild its own indexes and enforce visibility.
enum SessionSync {
    // Owned by the serial sync queue. A rewrite or replacement invalidates the pair.
    final class Cache {
        private var pairs=[String:[Int64]]()
        private let file:URL?
        private var dirty=false
        init(file:URL?=nil) {
            self.file=file
            if let file,let data=try? Data(contentsOf:file),
               let saved=try? JSONDecoder().decode([String:[Int64]].self,from:data) {pairs=saved}
        }
        func flush() {
            guard dirty,let file else{return}
            do {
                try Library.mkdir(file.deletingLastPathComponent())
                try JSONEncoder().encode(pairs).write(to:file,options:.atomic)
                dirty=false
            } catch { /* An unavailable cache only costs another comparison. */ }
        }
        private func stamp(_ url:URL)->[Int64]? {
            var st=stat()
            guard lstat(url.path,&st)==0,(st.st_mode & S_IFMT)==S_IFREG else{return nil}
            return [Int64(st.st_dev),Int64(bitPattern:st.st_ino),st.st_size,
                    Int64(st.st_ctimespec.tv_sec),Int64(st.st_ctimespec.tv_nsec),
                    Int64(st.st_mtimespec.tv_sec),Int64(st.st_mtimespec.tv_nsec)]
        }
        func matches(_ a:URL,_ b:URL)->Bool {
            guard let x=stamp(a),let y=stamp(b) else{return false}
            return pairs[a.path+"\n"+b.path]==x+y
        }
        func remember(_ a:URL,_ b:URL) {
            if let x=stamp(a),let y=stamp(b) {
                pairs[a.path+"\n"+b.path]=x+y
                if x[2]==y[2] {pairs[b.path+"\n"+a.path]=y+x}
                else {pairs.removeValue(forKey:b.path+"\n"+a.path)}
                dirty=true
            }
        }
    }
    enum Temporary:LocalizedError {
        case occupied, unfinished
        var errorDescription:String? {self == .occupied ? "会话正在使用。":"会话尚未写完。"}
    }
    struct Report {
        var skipped=0
        var waiting=Set<String>()
        var added=0, extended=0, pending=0, conflicts=0, failed=0
        var error:String?
        var incomplete:Bool {!waiting.isEmpty || pending+conflicts+failed>0 || error != nil}
        var detail:String {
            var lines=["新增 \(added) 条，续写 \(extended) 条，待索引 \(pending) 条，冲突 \(conflicts) 条，失败 \(failed) 条。"]
            lines.append("未变化跳过 \(skipped) 条，等待自动重试 \(waiting.count) 条。")
            if conflicts>0 {lines.append("两边记录不同或压缩状态不同，已保留两份原件。")}
            if let error {lines.append(error)}
            return lines.joined(separator:"\n")
        }
    }
    static func selection(_ ids:Set<String>?)->String {
        guard let ids else{return ""}
        let safe=ids.filter{UUID(uuidString:$0) != nil}.map{"'"+$0+"'"}
        return safe.isEmpty ? " AND 0":" AND id IN ("+safe.joined(separator:",")+")"
    }
    static func catalog(_ home:URL,only:Set<String>?=nil)throws->[String:String] {
        let file=home.appendingPathComponent("state_5.sqlite")
        guard file.resolvingSymlinksInPath().path==file.path else {throw Notice("历史目录含共享链接。")}
        let rows=try LocalThread.query(file,"SELECT id,rollout_path FROM threads WHERE archived=0 AND source IN ('cli','vscode') AND history_mode='paginated' AND attached_thread_parent_id IS NULL"+selection(only))
        var paths=[String:String]()
        for row in rows where UUID(uuidString:row[0]) != nil {paths[row[0]]=row[1]}
        return paths
    }
    static func locked<T>(_ home:URL,_ id:String,_ body:()throws->T)throws->T {
        let dir=home.appendingPathComponent("thread-writer-locks")
        try Library.mkdir(dir)
        let fd=open(dir.appendingPathComponent(id+".lock").path,O_CREAT|O_RDWR|O_NOFOLLOW|O_NONBLOCK,0o600)
        guard fd>=0 else {throw Notice("无法打开会话锁。")}
        defer {close(fd)}
        guard flock(fd,LOCK_EX|LOCK_NB)==0 else {
            if errno==EWOULDBLOCK {throw Temporary.occupied}
            throw Notice("无法获取会话锁。")
        }
        return try body()
    }
    static func prefix(_ shorter:URL,_ longer:URL)throws->Bool {
        let a=try FileHandle(forReadingFrom:shorter),b=try FileHandle(forReadingFrom:longer)
        defer {try? a.close();try? b.close()}
        while let data=try a.read(upToCount:1024*1024),!data.isEmpty {
            if try b.read(upToCount:data.count) != data {return false}
        }
        return true
    }
    static func relativePath(_ id:String,_ path:String)throws->String {
        let logical=path.hasSuffix(".jsonl.zst") ? String(path.dropLast(4)):path
        let parts=logical.split(separator:"/").suffix(5).map(String.init)
        guard parts.count==5,parts[0]=="sessions",parts[1...3].allSatisfy({!$0.isEmpty && $0.allSatisfy(\.isNumber)}),
              parts[4].hasPrefix("rollout-"),parts[4].hasSuffix("-"+id+".jsonl") else {throw Notice("会话路径不符合预期。")}
        return parts.joined(separator:"/")
    }
    static func importOne(_ id:String,_ path:String,from source:URL,to target:URL,known:String?,backup:URL,cache:Cache,allowed:()->Bool)throws->(Int,Int,Int) {
        let relative=try relativePath(id,path)
        let input=source.appendingPathComponent(relative),output=target.appendingPathComponent(relative)
        // Some old rows still name the former shared Home-B. Resolve only the
        // validated relative name inside this home, never write via that stale path.
        if let known,(try? relativePath(id,known)) != relative {return (0,0,1)}
        let compressed = !fm.fileExists(atPath:input.path)
        let src=compressed ? input.appendingPathExtension("zst"):input
        let dst=compressed ? output.appendingPathExtension("zst"):output
        let other=compressed ? output:output.appendingPathExtension("zst")
        if fm.fileExists(atPath:other.path) {return (0,0,1)}
        guard src.resolvingSymlinksInPath().path==src.path,dst.resolvingSymlinksInPath().path==dst.path,
              try src.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile==true else {throw Notice("会话文件无法验证。")}
        let exists=fm.fileExists(atPath:dst.path)
        if known != nil && !exists {return (0,0,1)}
        if exists {
            if cache.matches(src,dst) {return (0,0,0)}
            guard try dst.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile==true else {throw Notice("目标会话文件异常。")}
            let a=try src.resourceValues(forKeys:[.fileSizeKey])
            let b=try dst.resourceValues(forKeys:[.fileSizeKey])
            if (a.fileSize ?? 0)<=(b.fileSize ?? 0) {
                guard try prefix(src,dst) else{return (0,0,1)}
                cache.remember(src,dst)
                return (0,0,0)
            }
            if let known,URL(fileURLWithPath:known).standardizedFileURL.path != output.standardizedFileURL.path {
                return (0,0,1)
            }
            guard !compressed,try prefix(dst,src) else {return (0,0,1)}
        }
        if !compressed {
            let f=try FileHandle(forReadingFrom:src)
            defer {try? f.close()}
            let n=try f.seekToEnd()
            guard n>0 else {throw Notice("空会话。")}
            try f.seek(toOffset:n-1)
            guard try f.read(upToCount:1)==Data([10]) else {throw Temporary.unfinished}
        }
        let dir=dst.deletingLastPathComponent()
        try Library.mkdir(dir)
        let tmp=dir.appendingPathComponent(".import-"+UUID().uuidString)
        try fm.copyItem(at:src,to:tmp)
        defer {try? fm.removeItem(at:tmp)}
        guard allowed() else {throw Notice("目标已切换。")}
        let pending=target.appendingPathComponent(".companion-index-pending")
        if !fm.fileExists(atPath:pending.path) {try Data().write(to:pending,options:.atomic)}
        if exists {
            try Library.mkdir(backup)
            try fm.copyItem(at:dst,to:backup.appendingPathComponent(dst.lastPathComponent))
            guard allowed() else {throw Notice("同步已暂停。")}
            guard rename(tmp.path,dst.path)==0 else {throw Notice("无法更新会话。")}
        } else {
            try fm.moveItem(at:tmp,to:dst)
        }
        cache.remember(src,dst)
        return exists ? (0,1,0):(1,0,0)
    }
    static func run(from source:URL,to target:URL,backup:URL=Library.backups,cache:Cache=Cache(),only:Set<String>?=nil,allowed:()->Bool)throws->Report {
        var report=Report()
        guard allowed() else {throw Notice("同步已暂停。")}
        defer {cache.flush()}
        let incoming=try catalog(source,only:only),existing=try catalog(target,only:only)
        let all=Set(try LocalThread.query(target.appendingPathComponent("state_5.sqlite"),"SELECT id FROM threads WHERE 1"+selection(only)).map{$0[0]})
        let save=backup.appendingPathComponent("Sessions-"+target.lastPathComponent+"-"+UUID().uuidString)
        let marker=target.appendingPathComponent(".companion-index-pending")
        let interrupted=fm.fileExists(atPath:marker.path)
        var expected=Set<String>(),changed=Set<String>()
        for (id,path) in incoming {
            guard allowed() else {throw Notice("目标已切换，同步已暂停。")}
            if all.contains(id) && existing[id]==nil {continue}
            do {
                // Compare metadata before creating locks or reading any rollout content.
                if let known=existing[id] {
                    let rel=try relativePath(id,path)
                    let a=source.appendingPathComponent(rel),b=target.appendingPathComponent(rel)
                    if (try? relativePath(id,known))==rel {
                        let az=a.appendingPathExtension("zst"),bz=b.appendingPathExtension("zst")
                        if (!fm.fileExists(atPath:bz.path) && cache.matches(a,b)) ||
                            (!fm.fileExists(atPath:a.path) && !fm.fileExists(atPath:b.path) && cache.matches(az,bz)) {
                            report.skipped+=1;continue
                        }
                    }
                }
                let result=try locked(source,id) {
                    try locked(target,id) {
                        try importOne(id,path,from:source,to:target,known:existing[id],backup:save,cache:cache,allowed:allowed)
                    }
                }
                report.added+=result.0;report.extended+=result.1;report.conflicts+=result.2
                if result.2==0 {expected.insert(id)}
                if result.0+result.1>0 || !all.contains(id) && result.2==0 {changed.insert(id)}
            } catch is Temporary {
                report.waiting.insert(id)
            } catch {report.failed+=1;if report.error==nil {report.error=error.localizedDescription}}
        }
        if !expected.isSubset(of:all) || report.extended>0 || fm.fileExists(atPath:marker.path) {
            guard allowed() else {throw Notice("目标已切换，同步已暂停。")}
            // Use the CLI's ID lookup for small deltas. Unfinished bulk work
            // and clients without targeted repair fall back to pagination.
            var indexed = !interrupted && !changed.isEmpty && changed.count<=6
            if indexed {
                for id in changed {
                    guard allowed() else{throw Notice("同步已暂停。")}
                    if !Quota.indexThread(target,id:id) {indexed=false;break}
                }
                if indexed {indexed=changed.isSubset(of:try catalog(target,only:changed).keys)}
            }
            if !indexed && !Quota.reindex(target,allowed:allowed) {report.error="官方客户端未完成索引，请稍后重试。"}
            else if (try? fm.attributesOfItem(atPath:marker.path)[.type]) as? FileAttributeType == .typeRegular {try? fm.removeItem(at:marker)}
            var missing=expected.subtracting(try catalog(target,only:expected).keys)
            if !indexed && !missing.isEmpty {
                for id in missing.prefix(6) where allowed() {_=Quota.indexThread(target,id:id)}
                missing.subtract(try catalog(target,only:missing).keys)
            }
            report.pending=missing.count
            report.waiting.formUnion(missing)
        }
        return report
    }
}

extension Profile {
    var syncEnabled:Bool {prefs.bool(forKey:"sync."+id)}
    var fastHome:URL {root.appendingPathComponent("Home-Fast-"+id)}
    var hasLegacyLinks:Bool {
        id != "A" && (fm.fileExists(atPath:home.appendingPathComponent(".companion-shared").path) ||
            Library.paths.contains{(try? fm.destinationOfSymbolicLink(atPath:home.appendingPathComponent($0).path)) != nil})
    }
}

extension Helper {
    func configureSync(_ id:String) {
        guard let p=Profile.visible.first(where:{$0.id==id}),id != "A" else{return}
        if !p.syncEnabled && !alert("与主账号同步「"+p.displayName+"」？","将双向复制本地项目路径和可用会话全文，包括核验通过的快切目录。只对本人、同一信任范围的账号启用。冲突保留两份，不传播删除。关闭同步不会清除已导入的副本。","启用同步"){return}
        syncToken=UUID()
        syncSummary=p.syncEnabled ? "已关闭该账号同步":"已启用 · 可点同步立即执行"
        syncDetail=nil;syncWarning=false
        prefs.set(!p.syncEnabled,forKey:"sync."+id)
        if !p.syncEnabled {syncQueue.async {self.retryQueue.remove(id)}}
        update()
    }
    @objc func manualSync() {
        var windows=[(Profile,NSRunningApplication,Bool)]()
        for p in Profile.visible {
            if let app=instance(p.id) {windows.append((p,app,false))}
            if let app=fastInstance(p.id) {windows.append((p,app,true))}
        }
        if !windows.isEmpty {
            var index=0
            if windows.count>1 || windows[0].2 {
                let box=NSAlert()
                box.messageText="选择同步目标"
                box.informativeText="将项目和会话导入所选窗口。快切目录会在同步前核验登录和工作区。"
                let picker=NSPopUpButton(frame:NSRect(x:0,y:0,width:280,height:28))
                for (i,w) in windows.enumerated() {
                    picker.addItem(withTitle:"\(i+1) · "+w.0.nickname+(w.2 ? "（快切）":"（普通）"))
                }
                box.accessoryView=picker;box.addButton(withTitle:"开始同步");box.addButton(withTitle:"取消")
                guard box.runModal() == .alertFirstButtonReturn else{return}
                index=picker.indexOfSelectedItem
            }
            guard windows.indices.contains(index),!windows[index].1.isTerminated else{return}
            let (p,app,fast)=windows[index]
            syncAfterLaunch(p,app,manual:true,fast:fast);return
        }
        alert("没有已确认的目标窗口","请先通过助手启动目标账号，再点同步。")
    }
    func syncAfterLaunch(_ p:Profile,_ app:NSRunningApplication,manual:Bool=false,fast:Bool=false) {
        let profiles=Profile.visible
        if fast && !manual && !p.syncEnabled {
            syncToken=UUID();syncSummary="已切到快切窗口 · 请核对登录";syncDetail=nil;syncWarning=true;update()
            return
        }
        let secondary = !fast && p.id=="A" ? fastProfile:nil
        let dest=fast ? p.fastHome:p.home
        let sources:[Profile]
        if fast {sources=profiles.filter{$0.id=="A"}}
        else if p.id=="A" {sources=profiles.filter{$0.id != "A" && ($0.syncEnabled || $0.shared)}}
        else {sources=profiles.filter{$0.id=="A" && (p.syncEnabled || p.shared)}}
        guard !sources.isEmpty else {
            syncToken=UUID();syncSummary=nil;syncDetail=nil;syncWarning=false;update()
            if manual {alert("尚未设置同步账号","请在副账号的「…」菜单中启用与主账号同步。")}
            return
        }
        let token=UUID()
        syncToken=token
        syncSummary="正在同步项目和会话…";syncDetail=nil;syncWarning=false
        update()
        let pid=app.processIdentifier
        syncQueue.async {
            let allowed={ !app.isTerminated && app.processIdentifier==pid && self.syncToken==token }
            var lines=[String](),failed=false,added=0,waiting=0
            let desktop=fast ? root.appendingPathComponent("Desktop-Fast-"+p.id) :
                (p.id=="A" ? root.deletingLastPathComponent().appendingPathComponent("Codex"):root.appendingPathComponent("Desktop-"+p.id))
            var verified=false
            for _ in 0..<5 where allowed() {
                if WindowFocus.owns(pid,desktop.path,dest) {verified=true;break}
                Thread.sleep(forTimeInterval:1)
            }
            guard verified else {
                DispatchQueue.main.async {
                    guard self.syncToken==token else{return}
                    self.syncSummary="目录待核验 · 点同步重试";self.syncWarning=true;self.update()
                    if manual {self.alert("同步未开始","未确认目标窗口的目录。请等待客户端加载完毕后重试。")}
                }
                return
            }
            var inputs=sources.map{($0,$0.home,false)}
            if let secondary,secondary.syncEnabled {
                inputs.append((secondary,secondary.fastHome,true))
            }
            for (src,source,fromFast) in inputs {
                guard allowed() else{break}
                let shared = !fast && !fromFast && p.shared && src.shared
                if fast || fromFast {
                    guard (try? FastWindow.directories(fast ? p:src)) != nil else {
                        failed=true;lines.append("快切目录验证失败，未复制。");continue
                    }
                    let owner=fast ? p:src
                    guard let expected=FastWindow.login(owner.home),FastWindow.login(owner.fastHome)==expected else {
                        failed=true;lines.append("快切窗口账号或工作区尚未核实，未复制。请登录后重试。");continue
                    }
                }
                if !shared && (src.hasLegacyLinks || (!fast && p.hasLegacyLinks)) {
                    failed=true;lines.append("检测到旧共享链接，已跳过该账号。");continue
                }
                lines.append(src.nickname+(fromFast ? "（快切）":"")+" → "+p.nickname+(fast ? "（快切）":""))
                if !shared {
                    do {
                        let report=try SessionSync.run(from:source,to:dest,cache:self.syncCache,allowed:allowed)
                        lines.append(report.detail);added+=report.added+report.extended
                        if allowed() {
                            let route=RetryRoute(profile:p.id=="A" ? src.id:p.id,toMain:p.id=="A",fast:fast || fromFast)
                            self.retryQueue.record(route,report.waiting)
                            waiting+=report.waiting.count
                        }
                        failed = failed || report.failed>0 || report.conflicts>0 || report.error != nil
                    } catch {failed=true;lines.append("会话："+error.localizedDescription)}
                } else {lines.append("会话已使用同一历史库。")}
                guard allowed() else{break}
                do {
                    guard [source,dest].allSatisfy({fm.fileExists(atPath:$0.appendingPathComponent(".codex-global-state.sqlite").path)}) else {throw Notice("项目库尚未初始化，登录后请重试。")}
                    if shared {
                        _=try ProjectSync.merge([source],into:dest,showLocal:true,allowed:allowed)
                        lines.append("旧共享窗口的侧栏设置已合并。")
                    } else {
                        let counts=try ProjectSync.synchronize(source,into:dest,allowed:allowed)
                        lines.append("官方项目库共 \(counts.0) 个项目，本次新增 \(counts.2) 个，已归组 \(counts.1) 条会话。")
                    }
                } catch {failed=true;lines.append("项目："+error.localizedDescription)}
            }
            let detail=lines.joined(separator:"\n")+"\n官方侧栏可能按账号筛选或缓存列表。可重新打开窗口，或在历史与续聊中打开原对话。"
            let title=failed ? "同步未完成 · 点同步重试":waiting>0 ? "\(waiting) 条待自动重试":"同步完成 · 更新 \(added) 条会话"
            let warning=failed || waiting>0
            DispatchQueue.main.async {
                guard self.syncToken==token else{return}
                self.syncSummary=app.isTerminated ? "同步已暂停 · 点同步重试":title
                self.syncDetail=detail;self.syncWarning=warning || app.isTerminated
                self.update()
                if manual && !app.isTerminated {self.alert(title,detail)}
            }
        }
    }
}

// Confined to Helper.syncQueue. Pending work is independent of window focus.
struct RetryRoute:Hashable,Codable {
    let profile:String
    let toMain:Bool
    let fast:Bool
}
final class RetryQueue {
    struct Job:Codable {
        let ids:Set<String>
        let due:Date
        let delay:TimeInterval
    }
    private let defaults:UserDefaults?
    private let key="pendingSessions.v1"
    private(set) var jobs=[RetryRoute:Job]()
    init(defaults:UserDefaults?) {
        self.defaults=defaults
        if let data=defaults?.data(forKey:key),let saved=try? JSONDecoder().decode([RetryRoute:Job].self,from:data) {
            jobs=saved
        }
    }
    private func persist() {
        if jobs.isEmpty {defaults?.removeObject(forKey:key)}
        else if let data=try? JSONEncoder().encode(jobs) {defaults?.set(data,forKey:key)}
    }
    func remove(_ id:String) {
        jobs=jobs.filter{$0.key.profile != id}
        persist()
    }
    func record(_ route:RetryRoute,_ ids:Set<String>,retry:Bool=false) {
        if ids.isEmpty {jobs[route]=nil}
        else {
            let delay=retry ? min(60,(jobs[route]?.delay ?? 3)*2):3
            jobs[route]=Job(ids:ids,due:Date().addingTimeInterval(delay),delay:delay)
        }
        persist()
    }
}

extension Helper {
    func scheduleRetry() {
        syncQueue.asyncAfter(deadline:.now()+3) {
            for (route,job) in self.retryQueue.jobs where job.due<=Date() {
                self.retry(route,job.ids)
            }
            self.scheduleRetry()
        }
    }
    private func retry(_ route:RetryRoute,_ ids:Set<String>) {
        let token=syncToken
        guard let p=Profile.visible.first(where:{$0.id==route.profile}),p.id != "A",p.syncEnabled,
              Profile.visible.contains(where:{$0.id=="A"}) else {retryQueue.remove(route.profile);return}
        let local=route.fast ? p.fastHome:p.home
        let src=route.toMain ? local:primary,dst=route.toMain ? primary:local
        let key=route.toMain ? "A":(route.fast ? "fast."+p.id:p.id)
        let desktop=route.toMain ? root.deletingLastPathComponent().appendingPathComponent("Codex"):root.appendingPathComponent("Desktop-"+(route.fast ? "Fast-":"")+p.id)
        var remaining=ids
        defer {retryQueue.record(route,remaining,retry:true)}
        guard !p.hasLegacyLinks,
              let app=clients.first(where:{identity($0)==prefs.string(forKey:key)}),
              WindowFocus.owns(app.processIdentifier,desktop.path,dst) else{return}
        let allowed={ !app.isTerminated && self.syncToken==token && p.syncEnabled && !p.hasLegacyLinks }
        // Avoid starting an app-server while all waiting sessions are still busy.
        let ready=Set(ids.filter { id in
            guard UUID(uuidString:id) != nil else{return false}
            return (try? SessionSync.locked(src,id){try SessionSync.locked(dst,id){true}})==true
        })
        guard !ready.isEmpty,allowed() else{return}
        if route.fast {
            guard (try? FastWindow.directories(p)) != nil,let expected=FastWindow.login(p.home),
                  FastWindow.login(p.fastHome)==expected else{return}
        }
        do {
            let report=try SessionSync.run(from:src,to:dst,cache:syncCache,only:ready,allowed:allowed)
            guard allowed() else{return}
            remaining.subtract(ready)
            remaining.formUnion(report.waiting)
            let message=report.failed>0 || report.conflicts>0 || report.error != nil
                ? "补同步未完成 · 点同步查看":remaining.isEmpty ? "待处理会话已核对":"还有 \(remaining.count) 条待自动重试"
            let warning=report.incomplete || !remaining.isEmpty
            DispatchQueue.main.async {
                guard self.syncToken==token else{return}
                self.syncSummary=message;self.syncDetail=report.detail;self.syncWarning=warning;self.update()
            }
        } catch {
            // A switch or temporarily unavailable database leaves the original IDs queued.
        }
    }
}
