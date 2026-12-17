import Foundation

// Display-only claims. Never use these values to choose a login or authorize an action.
extension Profile {
    var nickname:String {
        if (id=="A" && name=="A · 主账号") || (id=="B" && name=="B · 备用账号") {return "账号 "+id}
        return name
    }
    struct Identity:Decodable {
        let email:String?
        let name:String?
        var display:String? {
            if let email=clean(email),email.contains("@"),!email.contains(where:{$0.isWhitespace}) {return email}
            return clean(name)
        }
        func clean(_ raw:String?)->String? {
            guard let s=raw?.trimmingCharacters(in:.whitespacesAndNewlines),!s.isEmpty,s.count<=320,
                  !s.unicodeScalars.contains(where:{CharacterSet.controlCharacters.contains($0)}) else {return nil}
            return s
        }
    }
    private struct Login:Decodable {
        struct Tokens:Decodable {let id_token:String?}
        let tokens:Tokens?
    }
    var localIdentity:Identity? {
        let path=home.appendingPathComponent("auth.json")
        guard let attr=try? path.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey]),
              attr.isRegularFile==true,attr.isSymbolicLink==false,(attr.fileSize ?? 0)<1048576,
              let data=try? Data(contentsOf:path),
              let login=try? JSONDecoder().decode(Login.self,from:data),
              let token=login.tokens?.id_token else{return nil}
        let parts=token.split(separator:".",omittingEmptySubsequences:false)
        guard parts.count==3 else{return nil}
        var text=parts[1].replacingOccurrences(of:"-",with:"+").replacingOccurrences(of:"_",with:"/")
        text+=String(repeating:"=",count:(4-text.count%4)%4)
        guard let claims=Data(base64Encoded:text) else{return nil}
        return try? JSONDecoder().decode(Identity.self,from:claims)
    }
    var displayName:String {localIdentity?.display ?? nickname}
}
