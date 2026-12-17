import AppKit
let W:CGFloat=1080,H:CGFloat=704
let im=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:Int(W*2),pixelsHigh:Int(H*2),bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
im.size=NSSize(width:W,height:H)
let g=NSGraphicsContext(bitmapImageRep:im)!
NSGraphicsContext.current=g
let cg=g.cgContext
func color(_ h:Int,_ a:CGFloat=1)->NSColor{NSColor(srgbRed:CGFloat(h>>16)/255,green:CGFloat(h>>8&255)/255,blue:CGFloat(h&255)/255,alpha:a)}
func rect(_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat)->NSRect{NSRect(x:x,y:H-y-h,width:w,height:h)}
let ink=0x192033, muted=0x71798B, line=0xE2E5ED,blue=0x4758EA
func box(_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat,_ r:CGFloat,_ fill:Int,_ border:Int?=nil){
 let p=NSBezierPath(roundedRect:rect(x,y,w,h),xRadius:r,yRadius:r)
 color(fill).setFill();p.fill()
 if let b=border {color(b).setStroke();p.lineWidth=1;p.stroke()}
}
func text(_ s:String,_ x:CGFloat,_ y:CGFloat,_ size:CGFloat,_ weight:NSFont.Weight = .regular,_ col:Int=ink,_ width:CGFloat=0){
 let a:[NSAttributedString.Key:Any]=[.font:NSFont.systemFont(ofSize:size,weight:weight),.foregroundColor:color(col)]
 let sz=(s as NSString).size(withAttributes:a)
 (s as NSString).draw(at:NSPoint(x:x+(width==0 ? 0:(width-sz.width)/2),y:H-y-sz.height/2),withAttributes:a)
}
func symbol(_ name:String,_ x:CGFloat,_ y:CGFloat,_ size:CGFloat,_ col:Int=muted){
 let image=NSImage(systemSymbolName:name,accessibilityDescription:nil)!.withSymbolConfiguration(.init(pointSize:size,weight:.medium))!
 let s=image.size
 let tint=NSImage(size:s)
 tint.lockFocus();image.draw(at:.zero,from:.zero,operation:.sourceOver,fraction:1)
 color(col).setFill();NSRect(origin:.zero,size:s).fill(using:.sourceAtop);tint.unlockFocus()
 tint.draw(in:rect(x-s.width/2,y-s.height/2,s.width,s.height))
}
func gradient(_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat,_ r:CGFloat,_ cols:[Int],_ angle:CGFloat){
 let path=NSBezierPath(roundedRect:rect(x,y,w,h),xRadius:r,yRadius:r)
 NSGradient(colors:cols.map{color($0)})!.draw(in:path,angle:angle)
}
gradient(0,0,W,H,0,[0xB8CDFB,0xD3E4FF,0xDDD9FD,0xB3C5F8],-24)
cg.saveGState()
cg.setShadow(offset:.init(width:0,height:-14),blur:35,color:color(0x293970,0.26).cgColor)
box(56,48,968,600,22,0xF7F8FC)
cg.restoreGState()
cg.saveGState()
NSBezierPath(roundedRect:rect(56,48,968,600),xRadius:22,yRadius:22).addClip()
box(56,48,968,54,0,0xFDFDFF)
box(56,101,968,1,0,0xE5E7EF)
for (i,c) in [0xFF5F57,0xFEBC2E,0x28C840].enumerated(){box(78+CGFloat(i)*20,69,12,12,6,c)}
let logo=NSImage(contentsOfFile:"../Assets/Companion.png")!
logo.draw(in:rect(449,59,32,32))
text("Codex 多账号助手",486,75,16,.semibold)
text("账号管理",88,152,26,.bold)
box(202,140,28,25,9,0xE9ECF6);text("3",202,152,14,.semibold,0x606A82,28)
box(702,133,151,38,10,0xffffff,0xDCE0EA)
symbol("arrow.clockwise",723,152,14,0x414B62);text("刷新全部额度",740,152,15,.medium,0x323C52)
gradient(865,133,127,38,10,[0x5869FC,0x4051E7],-80)
symbol("plus",887,152,14,0xffffff);text("添加账号",904,152,15,.semibold,0xffffff)
text("账号",111,209,14,.medium,muted)
text("5 小时剩余",440,209,14,.medium,muted)
text("每周剩余",649,209,14,.medium,muted)
let rows:[(String,String,Int,Int,Int,Int,Int,Int,String,String)]=[
 ("L","lin@studio.example",0x6578FA,0x4446D7,0xFFFFFF,0,33,49,"明天 00:48","12 月 19 日 12:41"),
 ("M","mira@studio.example",0xD5F5EF,0xACE8DC,0x126F65,1,100,53,"明天 03:45","12 月 19 日 14:17"),
 ("A","alex@studio.example",0xFEE4CF,0xFFCCA3,0x9D501A,2,12,81,"今天 23:30","12 月 20 日 09:20")]
for (i,item) in rows.enumerated(){
 let (letter,email,c1,c2,fg,_,short,long,a,b)=item
 let y=230+CGFloat(i)*114
 box(88,y,904,103,16,i==0 ? 0xEFF2FF : 0xFFFFFF,i==0 ? 0xA6B2FB : line)
 gradient(110,y+28,47,47,23.5,[c1,c2],-60)
 text(letter,110,y+51,22,.semibold,fg,47)
 text(email,172,y+36,16,.semibold)
 if i==0 {
  box(172,y+55,83,23,7,0xDDE4FF)
  box(181,y+63.5,6,6,3,blue)
  text("当前使用",193,y+66,12,.semibold,blue)
 }
 let xx:CGFloat=i==0 ? 265:172
 symbol(i==2 ? "lock":"link",xx+7,y+66,12,muted)
 text(i==2 ? "独立环境":"共享历史和项目",xx+20,y+66,12.5,.regular,muted)
 for (x,p,reset) in [(CGFloat(440),short,a),(CGFloat(649),long,b)] {
  let c = p<20 ? 0xE9852F : (p>75 ? 0x12A98F : 0x5266F2)
  text("\(p)%",x,y+28,20,.semibold,p<20 ? 0xC76B1B:ink)
  box(x,y+47,164,7,3.5,i==0 ? 0xDBE1F7:0xEAEFF5)
  box(x,y+47,164*CGFloat(p)/100,7,3.5,c)
  text(reset+" 重置",x,y+74,12.5,.regular,muted)
 }
 if i==0 {box(846,y+33,91,37,10,0xDEE5FF);text("返回客户端",846,y+51,14,.semibold,0x3F50CA,91)}
 else {box(846,y+33,91,37,10,0xFFFFFF,0xD8DDE9);text("切换账号",846,y+51,14,.medium,0x34405D,91)}
 symbol("ellipsis",961,y+51,16,0x66708A)
}
box(56,585,968,63,0,0xFFFFFF);box(56,585,968,1,0,0xE3E6EF)
for (i,v) in [("clock.arrow.circlepath","历史与续聊"),("externaldrive","历史备份"),("square.and.pencil","交接笔记")].enumerated(){
 let x=[CGFloat(99),232,348][i];symbol(v.0,x,616,15,0x4D5871);text(v.1,x+17,616,14,.medium,0x4D5871)
}
symbol("checkmark.circle.fill",780,616,14,0x15A48C)
text("已更新 3/3   ·   22:45",796,616,13,.regular,muted)
box(950,607,1,19,0,line);symbol("gearshape",980,616,17,0x56617B)
cg.restoreGState()
NSGraphicsContext.current=nil
try im.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"Accounts-v1.png"))
