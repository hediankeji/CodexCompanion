import Foundation

struct Meter:Codable {
    let percent:Int
    let reset:Date?
    func caption(at now:Date)->String {
        guard let reset else {return "暂无重置时间"}
        let cal=Calendar.current
        let f=DateFormatter()
        f.dateFormat="HH:mm"
        if reset <= now {return "已到重置时间，请刷新"}
        if cal.isDate(reset,inSameDayAs:now){return "今天 "+f.string(from:reset)+" 重置"}
        if let next=cal.date(byAdding:.day,value:1,to:now),cal.isDate(reset,inSameDayAs:next){return "明天 "+f.string(from:reset)+" 重置"}
        f.dateFormat="M 月 d 日 HH:mm"
        return f.string(from:reset)+" 重置"
    }
}
struct Reading:Codable {
    var short:Meter?
    var week:Meter?
    let date:Date
    let raw:String
    init?(_ limits:[String:Any],at now:Date=Date()){
        guard let s=Quota.format(limits,at:now) else{return nil}
        raw=s;date=now
        for key in ["primary","secondary"]{
            guard let w=limits[key] as? [String:Any],let u=w["usedPercent"] as? NSNumber else{continue}
            let m=Meter(percent:max(0,min(100,100-u.intValue)),reset:(w["resetsAt"] as? NSNumber).map{Date(timeIntervalSince1970:$0.doubleValue)})
            switch (w["windowDurationMins"] as? NSNumber)?.intValue {case 300:short=m;case 10080:week=m;default:break}
        }
    }
    // Versions through 2.2 stored only a formatted local string.
    init?(legacy:String,now:Date=Date()){
        let f=DateFormatter()
        f.locale=Locale(identifier:"en_US_POSIX")
        f.dateFormat="yyyy/MM/dd HH:mm"
        let year=Calendar.current.component(.year,from:now)
        func parsed(_ s:String,near reference:Date)->Date? {
            [year-1,year,year+1].compactMap{f.date(from:"\($0)/"+s)}.min{abs($0.timeIntervalSince(reference))<abs($1.timeIntervalSince(reference))}
        }
        guard let stamp=legacy.components(separatedBy:"· ").last,let time=parsed(stamp,near:now) else{return nil}
        raw=legacy;date=time
        let r=try! NSRegularExpression(pattern:#"(5h|周) 剩余 (\d+)%\s*(\d\d/\d\d \d\d:\d\d)?"#)
        let text=legacy as NSString
        for match in r.matches(in:legacy,range:NSRange(location:0,length:text.length)){
            guard let percent=Int(text.substring(with:match.range(at:2))), (0...100).contains(percent) else{continue}
            let range=match.range(at:3)
            let m=Meter(percent:percent,reset:range.location==NSNotFound ? nil:parsed(text.substring(with:range),near:time))
            if text.substring(with:match.range(at:1))=="5h" {short=m}else{week=m}
        }
        if short==nil && week==nil{return nil}
    }
    static func cached(_ id:String)->Reading? {
        if let data=prefs.data(forKey:"reading."+id),let r=try? JSONDecoder().decode(Self.self,from:data){return r}
        return prefs.string(forKey:"rate."+id).flatMap{Self(legacy:$0)}
    }
    func save(_ id:String){
        prefs.set(try? JSONEncoder().encode(self),forKey:"reading."+id)
        prefs.set(raw,forKey:"rate."+id)
    }
}
