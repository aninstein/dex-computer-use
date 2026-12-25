import AppKit
import AVFoundation
import WebKit
import ScreenCaptureKit
import ImageIO

struct InkPlan: Codable {
    let kind: String
    var speech: [String] = []
    var data: [Double] = []
    var labels: [String] = []
    var sourcePID:Int?
    var lines:[String]?
    var scene: String?
    var anchor = false
    init(_ kind: String) { self.kind = kind }
    enum CodingKeys: String, CodingKey { case kind, speech, data, labels, anchor, scene, sourcePID, lines }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(String.self,forKey:.kind)
        speech = try c.decodeIfPresent([String].self,forKey:.speech) ?? []
        labels = try c.decodeIfPresent([String].self,forKey:.labels) ?? []
        data = try c.decodeIfPresent([Double].self,forKey:.data) ?? []
        anchor = try c.decodeIfPresent(Bool.self,forKey:.anchor) ?? false
        guard speech.count <= 5, speech.allSatisfy({!$0.isEmpty && $0.count <= 96}),
              labels.count <= 8, labels.allSatisfy({$0.count <= 14}),
              data.count <= 8, data.allSatisfy({ $0 >= 0 && $0 <= 9999 }) else {throw Failure("画板内容过长")}
        switch kind {
        case "code":
            lines=try c.decode([String].self,forKey:.lines)
            sourcePID=try c.decode(Int.self,forKey:.sourcePID)
            guard labels.count==speech.count,speech.count>=2,lines?.count==speech.count,
                  lines?.allSatisfy({!$0.isEmpty && $0.count<=240})==true else {throw Failure("缺少代码步骤")}
        case "scene":
            scene=try c.decode(String.self,forKey:.scene)
            guard let scene,scene.utf16.count<=36000 else {throw Failure("无效动画")}
        case "open","close","save": guard speech.isEmpty else {throw Failure("无效画板指令")}
        case "lis": guard data.count>=2,speech.count==4 else {throw Failure("缺少递增序列")}
        case "flow": guard speech.count>=2,labels.count==speech.count else {throw Failure("缺少流程节点")}
        case "line","bar","pie","ring","radar","gantt","timeline":
            guard data.count>=2,labels.count==data.count,!speech.isEmpty else {throw Failure("缺少图表数据")}
        default: throw Failure("不支持的画板类型")
        }
    }
}
struct InkEvent: Decodable { let inkPlan: InkPlan; let cardId:String? }

@MainActor enum InkSettings {
    static var background=sharedDefaults.object(forKey:"inkBackgroundPercent") as? Int ?? 5
    static var elements=sharedDefaults.object(forKey:"inkElementPercent") as? Int ?? 15
    static func file(_ id:UUID)->URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures/Dex/画板-"+id.uuidString+".png")
    }
    static var values: JSON { ["background":background,"elements":elements] }
}

// Only this instance's own renderer can be reaped. The deadline runs outside
// both UI event loops, including when WebKit or the child process has frozen.
private final class InkWatch: @unchecked Sendable {
    private let timer = DispatchSource.makeTimerSource(queue:.global(qos:.userInitiated))
    init(_ process: Process) {
        timer.setEventHandler { [weak process] in
            guard let process, process.isRunning else { return }
            kill(process.processIdentifier,SIGKILL)
        }
        timer.schedule(deadline:.now()+12)
        timer.resume()
    }
    func pulse() { timer.schedule(deadline:.now()+4) }
    deinit {timer.cancel()}
}

@MainActor final class ScreenInk {
    static let shared = ScreenInk()
    private var process: Process?
    private var input: FileHandle?
    private var speaking = false
    private var narrating = false
    private var moving = false
    var activity:Controls.Activity {
        if speaking || moving {return .playing}
        return narrating ? .preparing : .idle
    }
    private var ended = -Double.infinity
    var audible: Bool {speaking || ProcessInfo.processInfo.systemUptime-ended < 0.65}
    func interrupt() {if narrating {close()}}
    var onFailure: (String)->Void = {_ in}
    private var snapshot:(String,UUID)?
    func save(_ id:String){
        guard displayed,input != nil,snapshot==nil else {
            let message=displayed ? "正在保存，请稍候" : "请先打开画板"
            if id.isEmpty {onFailure(message)}
            else {reply(["op":"cardReceipt","cardId":id,"board":["error":message]])}
            return
        }
        let token=UUID()
        snapshot=(id,token)
        send(["save":token.uuidString])
    }
    private func saved(_ code:UInt8){
        guard let (id,token)=snapshot else{return}
        snapshot=nil
        if id.isEmpty {return}
        var result=status
        let file=InkSettings.file(token)
        if code==75, FileManager.default.fileExists(atPath:file.path) {result["path"]=file.path}
        else {result["error"]=code==68 ? "请先允许屏幕录制" : code==66 ? "画板正在保存" : "未能保存截图"}
        reply(["op":"cardReceipt","cardId":id,"board":result])
    }
    private var displayed=false
    private var kind=""
    private var receiptID:String?
    private var step=0, total=0
    private func reply(_ event:JSON) {
        if let data=try? JSONSerialization.data(withJSONObject:event) {
            FileHandle.standardOutput.write(data+Data([10]))
        }
    }
    weak var companion:Controls?
    var onState: (String,Bool)->Void = {_,_ in}
    private func notify(_ text:String,_ active:Bool) {
        companion?.boardState(text,active:active,activity:activity)
        onState(text,active)
    }
    var status: JSON {
        ["displayed":displayed,"kind":kind,"moving":moving,"speaking":speaking,"step":step,"total":total,
         "background":InkSettings.background,"elements":InkSettings.elements]
    }
    private func finishReceipt(_ error:String?=nil) {
        guard let id=receiptID else{return}
        receiptID=nil
        var result=status
        result["error"]=error
        reply(["op":"cardReceipt","cardId":id,"board":result])
    }
    private func update() {
        let title=["code":"代码流程","lis":"最长递增子序列","flow":"流程图","pie":"饼图","ring":"环形图","line":"折线图",
                   "bar":"柱状图","radar":"雷达图","timeline":"时间线","gantt":"甘特图","scene":"动画"].first{$0.key==kind}?.value ?? "画板"
        if !displayed {notify("正在打开画板…",true)}
        else if speaking {notify("\(title) · 讲解 \(step)/\(total)",true)}
        else if moving {notify("画板 · 动画播放中",true)}
        else {notify("画板已开启 · 说说要画什么",true)}
    }
    func close() {
        saved(88)
        let wasOpen=process != nil
        displayed=false; kind="";step=0;total=0
        finishReceipt("画板在显示前已关闭")
        moving=false
        if speaking { ended=ProcessInfo.processInfo.systemUptime }
        speaking=false
        narrating=false
        if wasOpen {notify("画板已收起",false)}
        try? input?.close()
        input=nil
        if let process, process.isRunning { process.terminate() }
        process=nil
    }
    func configure() {send(InkSettings.values)}
    private func send(_ record: JSON) {
        guard let input, let bytes=try? JSONSerialization.data(withJSONObject:record) else {return}
        do { try input.write(contentsOf: bytes+Data([10])) } catch { close() }
    }
    func show(_ plan: InkPlan, id:String?=nil) throws {
        if plan.kind == "save" {save(id ?? "");return}
        if plan.kind == "close" { close();receiptID=id;finishReceipt();return }
        if let process, process.isRunning, plan.kind=="open",displayed {
            send(["edit":true]);receiptID=id;finishReceipt();update();return
        }
        close()
        receiptID=id
        kind=plan.kind;total=plan.speech.count
        narrating = !plan.speech.isEmpty
        update()
        let p=Process(), commands=Pipe(), events=Pipe()
        p.executableURL=Bundle.main.executableURL
        let screenID=(companion?.panel.screen?.deviceDescription[.init("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
        p.arguments=["--screen-ink",String(screenID)]
        p.standardInput=commands
        p.standardOutput=events
        p.standardError=FileHandle.nullDevice
        do {try p.run()} catch {
            finishReceipt("画板启动失败");close();notify("画板启动失败",false);throw error
        }
        process=p
        input=commands.fileHandleForWriting
        let watch=InkWatch(p)
        let reader=events.fileHandleForReading
        reader.readabilityHandler={ [weak self,weak p] file in
            let bytes=file.availableData
            if bytes.isEmpty { file.readabilityHandler=nil;return }
            watch.pulse()
            let states=bytes.filter { $0 != 46 }
            if states.isEmpty {return}
            Task { @MainActor in
                guard let self, let p, self.process === p else {return}
                for action in states {
                    if [66,68,75,88].contains(action) {self.saved(action)}
                    if action==77 || action==78 { self.moving = action==77; self.update() } // M / N
                    if action==82 {self.displayed=true;self.finishReceipt();self.update()}
                    if action==83 { self.speaking=true;self.step+=1;self.update() }
                    if action==69 {
                        self.speaking=false
                        self.narrating=false
                        self.ended=ProcessInfo.processInfo.systemUptime
                        self.update()
                    }
                }
            }
        }
        p.terminationHandler={ [weak self] done in
            reader.readabilityHandler=nil
            Task { @MainActor in
                guard let self, self.process === done else {return}
                let message:String?
                switch done.terminationStatus {
                case 0: message=nil
                case 5: message="画板朗读失败，请检查语音服务设置。"
                case 6: message=SpeechServiceError.doubaoForbidden.localizedDescription
                default: message="画板意外停止，已释放屏幕。"
                }
                if let message {self.finishReceipt(message)}
                self.close()
                if let message {self.onFailure(message)}
            }
        }
        var request=InkSettings.values
        if let panel=companion?.panel, panel.isVisible {
            let box=panel.frame
            request["avoid"]=[box.minX,box.minY,box.width,box.height]
        }
        request["plan"]=try JSONSerialization.jsonObject(with:JSONEncoder().encode(plan))
        send(request)
    }
}

private final class BoardWindow: NSPanel {
    override var canBecomeKey:Bool {true}
    override var canBecomeMain:Bool {false}
}
private final class BoardWeb: WKWebView {
    override func acceptsFirstMouse(for event:NSEvent?)->Bool {true}
}

@MainActor final class InkRenderer: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    private let panel=BoardWindow(contentRect:.zero,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
    private let exitBar=NSPanel(contentRect:.zero,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
    private var web:BoardWeb!
    private var ticker:Timer?
    private var program:Task<Void,Never>?
    private var ready=false, pass=false, drawing=false
    private var regions=[CGRect]()
    private var initial:JSON?
    private var elements=15
    private var focused:AXUIElement?
    private var focusedPID:pid_t=0
    private var heartbeat=false
    private var lastPing=0.0
    private let toggle=NSButton()
    private let screen:NSScreen = {
        guard let arg=CommandLine.arguments.dropFirst(2).first,let id=UInt32(arg),
              let match=NSScreen.screens.first(where:{($0.deviceDescription[.init("NSScreenNumber")] as? NSNumber)?.uint32Value==id})
        else {exit(2)}
        return match
    }()

    private let camera=NSButton()
    private let result=NSButton()
    private var resultTimer:Task<Void,Never>?
    private var saved:URL?
    private var saving=false
    private var automatic:UUID?
    private lazy var cursor=AgentCursor(overlay:screen.frame)

    private func setupCamera(_ bar:NSView) {
        camera.frame=CGRect(x:117,y:3,width:38,height:32)
        camera.image=NSImage(systemSymbolName:"camera.fill",accessibilityDescription:"保存画板截图")
        camera.setAccessibilityLabel("保存画板截图")
        camera.toolTip="保存画板截图 · 当前屏幕和图形"
        camera.action = #selector(photograph)
        result.frame=CGRect(x:158,y:3,width:225,height:32)
        result.action = #selector(reveal)
        result.isHidden=true
        for b in [camera,result] {
            b.isBordered=false;b.contentTintColor = .white;b.target=self;bar.addSubview(b)
        }
    }
    private func feedback(_ message:String, file:URL?=nil) {
        saved=file
        resultTimer?.cancel()
        result.title=message
        result.toolTip=file?.path ?? message
        exitBar.setContentSize(NSSize(width:390,height:38))
        result.isHidden=false
        resultTimer=Task { [weak self] in
            try? await Task.sleep(for:.seconds(5))
            if !Task.isCancelled {
                self?.result.isHidden=true
                self?.exitBar.setContentSize(NSSize(width:160,height:38))
            }
        }
    }
    @objc private func reveal(){
        if let saved {NSWorkspace.shared.activateFileViewerSelecting([saved])}
        else if !CGPreflightScreenCaptureAccess(){Task {await PrivacyAccess.screen.prompt()}}
    }
    // Target the actual button, even in pass-through mode. Never send a global
    // mouse event that could hit another application if the overlay disappears.
    private func autoSave(_ token:UUID){
        guard !saving, automatic==nil else {event("B");return}
        automatic=token
        let p=exitBar.convertPoint(toScreen:CGPoint(x:camera.frame.midX,y:camera.frame.midY))
        let delay=cursor.fly(to:CGPoint(x:p.x-screen.frame.minX,y:screen.frame.maxY-p.y),speed:0.7)
        Task {
            try? await Task.sleep(for:.seconds(delay))
            guard automatic==token,exitBar.isVisible else {automatic=nil;event("B");return}
            cursor.press()
            camera.performClick(nil)
        }
    }
    @objc private func photograph(){
        guard !saving else{return}
        let token=automatic
        automatic=nil
        saving=true
        camera.isEnabled=false
        Task {
            defer {camera.isEnabled=true;saving=false}
            guard CGPreflightScreenCaptureAccess() else {
                feedback("需要屏幕录制权限 · 点此授权")
                if token != nil {event("D")}
                return
            }
            do {
                let url=InkSettings.file(token ?? UUID())
                try await capture(url)
                feedback("已存到图片 / Dex  ↗",file:url)
                if token != nil {event("K")}
            } catch {
                feedback("截图失败，请检查屏幕和目录权限")
                if token != nil {event("X")}
            }
        }
    }
    private func capture(_ url:URL) async throws {
        let all=try await SCShareableContent.excludingDesktopWindows(false,onScreenWindowsOnly:true)
        guard let number=screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let display=all.displays.first(where:{$0.displayID==number.uint32Value}),
              all.windows.contains(where:{$0.windowID==panel.windowNumber}),
              let app=NSWorkspace.shared.frontmostApplication,!secureInput(app.processIdentifier)
        else {throw Failure("当前屏幕不可用")}
        let excluded=all.windows.filter{ w in
            guard let owner=w.owningApplication else{return false}
            if owner.processID==getpid(){return w.windowID != panel.windowNumber}
            return owner.bundleIdentifier.hasPrefix("io.github.aninstein.dex-computer-use") && w.windowLayer>0
        }
        let filter=SCContentFilter(display:display,excludingWindows:excluded)
        let config=SCStreamConfiguration()
        config.width=Int(screen.frame.width*screen.backingScaleFactor)
        config.height=Int(screen.frame.height*screen.backingScaleFactor)
        config.showsCursor=false
        let image:CGImage
        do {
            defer {web.evaluateJavaScript("document.body.classList.remove('snapshot')",completionHandler:nil)}
            _ = try await web.evaluateJavaScript("document.body.classList.add('snapshot');true")
            try await Task.sleep(for:.milliseconds(80))
            image=try await SCScreenshotManager.captureImage(contentFilter:filter,configuration:config)
        }
        try await Task.detached(priority:.userInitiated){
            let bytes=NSMutableData()
            guard let dst=CGImageDestinationCreateWithData(bytes,"public.png" as CFString,1,nil) else {throw Failure("PNG 编码失败")}
            CGImageDestinationAddImage(dst,image,nil)
            guard CGImageDestinationFinalize(dst) else {throw Failure("PNG 编码失败")}
            try FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            try (bytes as Data).write(to:url,options:.withoutOverwriting)
        }.value
    }
    private func event(_ mark:String) { FileHandle.standardOutput.write(Data(mark.utf8)) }
    func start() {
        guard let resource=Bundle.main.url(forResource:"ScreenInk",withExtension:"html") else {exit(2)}
        for window in [panel,exitBar] {
            window.isOpaque=false
            window.backgroundColor = .clear
            window.hasShadow=false
            window.hidesOnDeactivate=false
            window.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
            window.level=NSWindow.Level(rawValue:Int(CGWindowLevelForKey(.overlayWindow)))
        }
        panel.title="Dex · 屏幕画板"
        panel.setFrame(screen.frame,display:false)
        panel.ignoresMouseEvents=true
        let config=WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(self,name:"ink")
        web=BoardWeb(frame:panel.contentView!.bounds,configuration:config)
        web.setValue(false,forKey:"drawsBackground")
        web.navigationDelegate=self
        panel.contentView=web
        exitBar.title="Dex · 关闭画板"
        exitBar.level=NSWindow.Level(rawValue:panel.level.rawValue+1)
        exitBar.setFrame(CGRect(x:screen.visibleFrame.minX+12,y:screen.visibleFrame.maxY-49,width:160,height:38),display:false)
        let bar=exitBar.contentView!
        bar.wantsLayer=true
        bar.layer?.backgroundColor=NSColor(srgbRed:0.09,green:0.09,blue:0.16,alpha:0.96).cgColor
        bar.layer?.cornerRadius=14
        let close=NSButton(frame:CGRect(x:4,y:3,width:34,height:32))
        close.image=NSImage(systemSymbolName:"xmark.circle.fill",accessibilityDescription:"关闭画板")
        close.imageScaling = .scaleProportionallyUpOrDown
        close.toolTip="关闭画板并停止讲解"
        close.action = #selector(quit)
        toggle.frame=CGRect(x:38,y:3,width:80,height:32)
        toggle.action = #selector(switchMode)
        for b in [close,toggle] {
            b.isBordered=false;b.contentTintColor = .white;b.target=self;bar.addSubview(b)
        }
        setupCamera(bar)
        web.loadFileURL(resource,allowingReadAccessTo:resource)
        NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(quit),
            name:NSWorkspace.sessionDidResignActiveNotification,object:nil)
        NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(quit),
            name:NSWorkspace.willSleepNotification,object:nil)
        DispatchQueue.global().async {
            while let line=readLine() {
                guard let json=try? JSONSerialization.jsonObject(with:Data(line.utf8)) as? JSON else {continue}
                DispatchQueue.main.async {self.receive(json)}
            }
            exit(0)
        }
    }
    @objc private func quit(){panel.ignoresMouseEvents=true;exit(0)}
    @objc private func switchMode(){setPass(!pass)}
    private func setPass(_ value:Bool){
        pass=value;drawing=false
        toggle.title=value ? "恢复编辑" : "穿透"
        if value {
            panel.ignoresMouseEvents=true
            if panel.isKeyWindow { panel.orderOut(nil);panel.orderFrontRegardless() }
        }
        web.evaluateJavaScript("setPass(\(value)); publishHits()")
    }
    func webViewWebContentProcessDidTerminate(_ webView:WKWebView){exit(3)}
    func webView(_ webView:WKWebView,didFinish navigation:WKNavigation!) {
        ready=true
        if let json=initial {initial=nil;receive(json)}
        ticker=Timer(timeInterval:1.0/60,repeats:true){[weak self] _ in
            MainActor.assumeIsolated {self?.refresh()}
        }
        RunLoop.main.add(ticker!,forMode:.common)
    }
    private func refresh(){
        let now=ProcessInfo.processInfo.systemUptime
        if now-lastPing>0.35 && !heartbeat {
            lastPing=now;heartbeat=true
            web.evaluateJavaScript("typeof publishHits === 'function'"){ [weak self] ok,_ in
                if ok as? Bool == true {self?.event(".");self?.heartbeat=false}
            }
        }
        guard !pass else {return}
        let point=panel.convertPoint(fromScreen:NSEvent.mouseLocation)
        let hit=CGPoint(x:point.x,y:panel.frame.height-point.y)
        let down=NSEvent.pressedMouseButtons & 1 != 0
        let accepts=drawing || regions.contains{$0.contains(hit)}
        if !down && panel.ignoresMouseEvents == accepts {panel.ignoresMouseEvents = !accepts}
    }
    private func receive(_ record:JSON) {
        guard ready else {
            if initial == nil {initial=record} else {initial?.merge(record){_,new in new}}
            return
        }
        if let save=record["save"] as? String,let token=UUID(uuidString:save){autoSave(token);return}
        if record["edit"] != nil {setPass(false);return}
        let bg=record["background"] as? Int ?? 5
        elements=record["elements"] as? Int ?? 15
        panel.backgroundColor=NSColor(srgbRed:0.12,green:0.13,blue:0.24,alpha:CGFloat(bg)/100)
        var avoid=[Double]()
        if let f=record["avoid"] as? [Double],f.count==4 {
            avoid=[f[0]-screen.frame.minX,screen.frame.maxY-f[1]-f[3],f[2],f[3]]
        }
        web.callAsyncJavaScript("inkPreferences(alpha,topInset,avoid)",
            arguments:["alpha":elements,"topInset":Int(screen.frame.maxY-screen.visibleFrame.maxY)+10,"avoid":avoid],
            in:nil,in:.page,completionHandler:nil)
        guard let plan=record["plan"] as? JSON else {return}
        panel.orderFrontRegardless()
        exitBar.orderFrontRegardless()
        setPass(false)
        let scene=plan["scene"] as? String ?? ""
        web.callAsyncJavaScript("return scene ? drawScene(JSON.parse(scene)) : false",
                                arguments:["scene":scene],in:nil,in:.page) { [weak self] result in
            guard let self else {return}
            guard case .success(let pass)=result else {exit(4)}
            if pass as? Bool == true {self.setPass(true)}
            if (plan["speech"] as? [String])?.isEmpty != false {self.event("R");return}
            self.program=Task { [weak self] in
                do {try await self?.perform(plan)}
                catch SpeechServiceError.doubaoForbidden {self?.event("F");exit(6)}
                catch {self?.event("F");exit(5)}
                self?.event("E")
            }
        }
    }
    func userContentController(_ controller:WKUserContentController,didReceive message:WKScriptMessage){
        guard message.frameInfo.isMainFrame else {return}
        if let info=message.body as? JSON, let rects=info["rects"] as? [[Double]] {
            drawing=info["draw"] as? Bool == true
            regions=rects.compactMap { r in
                guard r.count==4 else {return nil}
                return CGRect(x:r[0],y:r[1],width:r[2],height:r[3])
            }
            return
        }
        switch message.body as? String {
        case "motionStart":event("M")
        case "motionEnd":event("N")
        case "quit":quit()
        case "pass":setPass(true)
        case "focus":panel.makeKeyAndOrderFront(nil);panel.makeFirstResponder(web)
        default:break
        }
    }
}

extension InkRenderer {
    // Re-query the range for each cue. Only an exact, visible text match gets
    // an underline. The document stays local and is never appended to a prompt.
    private func rangeForStep(_ step:Int,_ plan:JSON)->JSON? {
        guard AXIsProcessTrusted(), let app=NSWorkspace.shared.frontmostApplication,
              !secureInput(app.processIdentifier) else {return nil}
        if focused == nil {
            focusedPID=app.processIdentifier
            focused=axElement(AXUIElementCreateApplication(focusedPID),kAXFocusedUIElementAttribute)
        }
        guard focusedPID==app.processIdentifier, let field=focused,
              attribute(field,kAXRoleAttribute) as? String=="AXTextArea",
              let string=attribute(field,kAXValueAttribute) as? String,string.utf16.count<100000 else{return nil}
        let patterns=[#"d(?:p)?\s*=\s*\[1\]\s*\*\s*len\(\w+\)"#,
                      #"if\s+\w+\[j\]\s*<\s*\w+\[i\]\s*:"#,
                      #"d(?:p)?\[i\]\s*=\s*max\([^\n]+\)"#,
                      #"return\s+max\(d(?:p)?[^\n]*\)"#]
        let r:NSRange
        if let lines=plan["lines"] as? [String] {
            guard lines.indices.contains(step),plan["sourcePID"] as? Int == Int(focusedPID) else{return nil}
            let doc=string as NSString
            r=doc.range(of:lines[step])
            guard r.location != NSNotFound, r==doc.range(of:lines[step],options:.backwards) else{return nil}
        } else {
            guard patterns.indices.contains(step) else{return nil}
            r=(string as NSString).range(of:patterns[step],options:.regularExpression)
            guard r.location != NSNotFound else{return nil}
        }
        var range=CFRange(location:r.location,length:r.length)
        var ref:CFTypeRef?
        guard let value=AXValueCreate(.cfRange,&range),
              AXUIElementCopyParameterizedAttributeValue(field,kAXBoundsForRangeParameterizedAttribute as CFString,value,&ref) == .success,
              let ref,CFGetTypeID(ref)==AXValueGetTypeID() else{return nil}
        var rect=CGRect.zero
        guard AXValueGetValue(ref as! AXValue,.cgRect,&rect), rect.width>5,rect.height>5 else{return nil}
        let x=rect.midX-screen.frame.minX
        let y=rect.maxY-(NSScreen.screens[0].frame.maxY-screen.frame.maxY)
        guard x>=0,x<=screen.frame.width,y>=0,y<screen.frame.height else{return nil}
        return ["x":x,"y":y,"width":rect.width]
    }

    private func narrationAudio(_ text:String) async throws -> Data {
        if sharedDefaults.bool(forKey:"speech.board"), SpeechSource.output != .system {
            return try await SpeechSource.output.synthesize(text)
        }
        let file=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".aiff")
        defer {try? FileManager.default.removeItem(at:file)}
        let process=Process()
        process.executableURL=URL(fileURLWithPath:"/usr/bin/say")
        process.arguments=["-v","Tingting","-r","212","-o",file.path,"--",text]
        process.standardInput=FileHandle.nullDevice
        process.standardOutput=FileHandle.nullDevice
        try process.run()
        while process.isRunning {try await Task.sleep(for:.milliseconds(30))}
        guard process.terminationStatus==0 else{throw Failure("无法生成旁白")}
        return try Data(contentsOf:file)
    }

    private func speakCue(_ text:String, _ cue:JSON) async throws {
        let audio=try AVAudioPlayer(data:await narrationAudio(text))
        try Task.checkCancellation()
        audio.prepareToPlay()
        let _: Bool = try await withCheckedThrowingContinuation { continuation in
            web.callAsyncJavaScript("presentCue(cue); return true",arguments:["cue":cue],in:nil,in:.page) { result in
                continuation.resume(with:result.map { _ in true })
            }
        }
        guard audio.play() else {throw Failure("无法播放旁白")}
        event(cue["step"] as? Int == 0 ? "SR" : "S")
        while audio.isPlaying {try await Task.sleep(for:.milliseconds(40))}
        try await Task.sleep(for:.milliseconds(170))
    }

    private func perform(_ plan:JSON) async throws {
        guard let speech=plan["speech"] as? [String] else {return}
        for (index,text) in speech.enumerated() {
            var cue:JSON=["plan":plan,"step":index]
            if plan["anchor"] as? Bool==true {cue["line"]=rangeForStep(index,plan)}
            try await speakCue(text,cue)
        }
    }
}
