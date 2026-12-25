import Security
import LocalAuthentication
import SwiftUI

enum SpeechServiceError: LocalizedError {
    case doubaoForbidden
    var errorDescription:String? {"豆包拒绝了语音请求（403），请检查对应服务是否已开通并授权。"}
}

enum SpeechKeyState: Equatable {
    case checking, missing, saved, unknown

    static func lookup(_ status:OSStatus) -> Self {
        switch status {
        case errSecSuccess: return .saved
        case errSecItemNotFound: return .missing
        default: return .unknown
        }
    }

    func label(editing:Bool) -> String {
        if editing {return self == .saved ? "新密钥未保存" : "密钥未保存"}
        switch self {
        case .checking: return "正在检查密钥"
        case .missing: return "未设置密钥"
        case .saved: return "密钥已保存"
        case .unknown: return "无法确认密钥状态"
        }
    }
}

enum SpeechSource: String, CaseIterable {
    case system, doubao, moss
    static var localAnalyzer:Bool {
        if #available(macOS 26, *) {return true}
        return false
    }
    static var input:SpeechSource { selected("speech.input") }
    static var output:SpeechSource { selected("speech.output") }
    static func selected(_ name:String) -> SpeechSource {
        SpeechSource(rawValue:sharedDefaults.string(forKey:name) ?? "") ?? .system
    }
    var title:String {
        switch self { case .system:return "本机"; case .doubao:return "豆包"; case .moss:return "MOSS" }
    }
    static let mossVoice = "94aa4989-c7e9-5007-ae42-ab401823e6c9"

    private var query: JSON { [
        kSecClass as String:kSecClassGenericPassword,
        kSecAttrService as String:(Bundle.main.bundleIdentifier ?? sharedBundle) + ".voice",
        kSecAttrAccount as String:self == .moss ? "moss" : "volcengine"
    ] }

    func keyState() -> SpeechKeyState {
        var lookup = query
        let context = LAContext()
        context.interactionNotAllowed = true
        lookup[kSecUseAuthenticationContext as String] = context
        lookup[kSecReturnAttributes as String] = true
        return .lookup(SecItemCopyMatching(lookup as CFDictionary,nil))
    }

    func setKey(_ key:String?) throws {

        guard let key else {
            guard [errSecSuccess,errSecItemNotFound].contains(SecItemDelete(query as CFDictionary))
            else { throw Failure("无法删除钥匙串中的密钥。") }
            return
        }
        guard (1...4096).contains(key.utf8.count),key.utf8.allSatisfy({ (33...126).contains($0) }) else {throw Failure("请核对 API Key，不能有空格或换行。")}
        var item = query
        let data = Data(key.utf8)
        item[kSecValueData as String] = data
        var result = SecItemAdd(item as CFDictionary,nil)
        if result == errSecDuplicateItem {
            result = SecItemUpdate(query as CFDictionary,[kSecValueData as String:data] as CFDictionary)
        }
        guard result == errSecSuccess else { throw Failure("无法保存到登录钥匙串。") }
    }

    func apiKey() throws -> String {
        var lookup = query
        lookup[kSecReturnData as String] = true
        var item:CFTypeRef?
        guard SecItemCopyMatching(lookup as CFDictionary,&item) == errSecSuccess,
              let data = item as? Data,let key = String(data:data,encoding:.utf8)
        else { throw Failure("请在语音设置保存\(title) API Key，并允许访问钥匙串。") }
        return key
    }

    func send(_ req:URLRequest) async throws -> Data {
        let session = URLSession(configuration:.ephemeral,delegate:NoRedirects(),delegateQueue:nil)
        defer { session.invalidateAndCancel() }
        let (bytes,response) = try await session.bytes(for:req)
        if self == .doubao,(response as? HTTPURLResponse)?.statusCode == 403 {
            throw SpeechServiceError.doubaoForbidden
        }
        guard let http = response as? HTTPURLResponse,(200...299).contains(http.statusCode)
        else { throw Failure("\(title) 语音请求失败，请检查密钥、音色和服务开通状态。") }
        if self == .doubao, let code = http.value(forHTTPHeaderField:"X-Api-Status-Code"),code != "20000000" {
            throw Failure("豆包识别失败，状态码 \(code)。")
        }
        var result = Data()
        for try await byte in bytes {
            guard result.count < 8_388_608 else { throw Failure("语音数据过大。") }
            result.append(byte)
        }
        return result
    }

    func recognize(_ wave:Data) async throws -> String {
        if self == .doubao { return try await Doubao.recognize(wave) }
        guard self == .moss else { throw Failure("未选择云端听写。") }
        let req = try Self.mossRequest(key:apiKey(),wave:wave)
        return try Self.transcript(await send(req))
    }

    func synthesize(_ text:String) async throws -> Data {
        if self == .doubao { return try await Doubao.synthesize(text) }
        guard self == .moss else { throw Failure("未选择云端朗读。") }
        let voice = sharedDefaults.string(forKey:"moss.voice") ?? Self.mossVoice
        let req = try Self.mossRequest(key:apiKey(),text:text,voice:voice)
        return try await send(req)
    }

    static func transcript(_ data:Data) throws -> String {
        guard let obj = try? JSONSerialization.jsonObject(with:data) as? JSON,
              let value = obj["text"] as? String,
              !value.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
        else { throw Failure("MOSS 未识别到文字，请重试。") }
        return value
    }

    static func mossRequest(key:String,wave:Data?=nil,text:String="",voice:String="") throws -> URLRequest {
        let endpoint = wave == nil ? "speech" : "transcriptions"
        var req = URLRequest(url:URL(string:"https://api.mosi.cn/v1/audio/"+endpoint)!,timeoutInterval:40)
        req.httpMethod = "POST"
        req.setValue("Bearer "+key,forHTTPHeaderField:"Authorization")
        if let wave {
            let boundary = UUID().uuidString
            req.setValue("multipart/form-data; boundary="+boundary,forHTTPHeaderField:"Content-Type")
            var body = Data()
            for (name,value) in [("model","moss-transcribe-diarize-pro"),("response_format","json")] {
                body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
            }
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"speech.wav\"\r\nContent-Type: audio/wav\r\n\r\n".utf8))
            body.append(wave)
            body.append(Data("\r\n--\(boundary)--\r\n".utf8))
            req.httpBody = body
        } else {
            req.setValue("application/json",forHTTPHeaderField:"Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject:[
                "model":"moss-tts-1.5-flash","input":text,"voice_id":voice.isEmpty ? mossVoice : voice,
                "response_format":"mp3","delivery_method":"audio"
            ])
        }
        return req
    }
}

struct CLISpeechSettings:View {
    @AppStorage("speech.input") private var input = SpeechSource.system
    @AppStorage("speech.output") private var output = SpeechSource.system
    @AppStorage("speaker") private var speaker = Doubao.speaker
    @AppStorage("moss.voice") private var mossVoice = SpeechSource.mossVoice
    @AppStorage("autoSpeak") private var autoSpeak = false
    @AppStorage("speech.board") private var board = false
    @Environment(\.dismiss) private var dismiss
    private func source(_ label:String,_ value:Binding<SpeechSource>) -> some View {
        HStack {
            Text(label)
            Spacer()
            Picker(label,selection:value) {
                ForEach(SpeechSource.allCases,id:\.self) { Text($0.title).tag($0) }
            }.labelsHidden().pickerStyle(.segmented).frame(width:300)
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:15) {
            HStack { Text("语音设置").font(.title2.bold()); Spacer(); Button("完成") { dismiss() } }
            source("语音转文字",$input)
            source("回复朗读",$output)
            Toggle("自动朗读浮窗结果",isOn:$autoSpeak)
            if output != .system {
                Toggle("画板旁白也使用此服务",isOn:$board)
            }
            Text(input == .system ? "本机听写在停顿后提交。可在浮窗的「调节」中关闭自动发送。" :
                "单次听写点停止上传，限 30 秒。")
                .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            if input != .system || output != .system {
                Text("云端听写会上传录音，云端朗读会上传朗读文字，服务可能计费。密钥保存在本机钥匙串中。")
                    .foregroundStyle(.orange).fixedSize(horizontal:false,vertical:true)
            }
            ForEach([SpeechSource.doubao,.moss],id:\.self) { provider in
                if input == provider || output == provider {
                    Divider()
                    SpeechCredentials(provider:provider,voice:provider == .moss ? $mossVoice : $speaker,
                                      showVoice:provider == output) {
                        if input == provider { input = .system }
                        if output == provider { output = .system }
                    }
                }
            }
        }.padding(24).frame(width:530).textFieldStyle(.roundedBorder)
         .onChange(of:output) { board = false }
    }
}

private struct SpeechCredentials:View {
    let provider:SpeechSource
    @Binding var voice:String
    let showVoice:Bool
    let removed:()->Void
    @State private var key = ""
    @State private var state = SpeechKeyState.checking
    @State private var failure = ""
    @State private var deleting = false
    private var draft:String { key.trimmingCharacters(in:.whitespacesAndNewlines) }
    private var badge:some View {
        let saved = state == .saved && key.isEmpty
        let color:Color = saved ? .green : state == .checking && key.isEmpty ? .secondary : .orange
        return HStack(spacing:4) {
            Image(systemName:saved ? "checkmark.circle.fill" : key.isEmpty ? "key.fill" : "pencil")
            Text(state.label(editing:!key.isEmpty))
        }
        .font(.callout.weight(.semibold))
        .foregroundStyle(color)
        .padding(.horizontal,9).padding(.vertical,4)
        .background(color.opacity(0.12),in:Capsule())
        .accessibilityElement(children:.combine)
    }
    private func save(_ value:String?) {
        do {
            try provider.setKey(value)
            state = value == nil ? .missing : .saved
            key = ""
            failure = ""
            if value == nil {removed()}
        } catch { failure = error.localizedDescription }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:9) {
            HStack {
                Text(provider.title).font(.headline)
                badge
                Spacer()
                Link("管理 API Key ↗",destination:provider == .doubao ? Doubao.keys : URL(string:"https://platform.moss.cn/app/")!)
            }
            if showVoice { HStack { Text("音色 ID"); TextField("留空使用默认音色",text:$voice) } }
            HStack {
                SecureField(state == .saved ? "输入新 API Key 可替换当前密钥" : "输入" + provider.title + " API Key",text:$key)
                    .accessibilityLabel(provider.title + " API Key")
                    .onChange(of:key) { failure = "" }
                Button("保存") {save(draft)}
                    .disabled(draft.isEmpty || state == .checking)
                Button("删除密钥") {deleting=true}
                    .disabled(state == .missing || state == .checking)
                    .confirmationDialog("删除"+provider.title+"密钥并切回本机？",isPresented:$deleting) {
                        Button("删除密钥",role:.destructive) {save(nil)}
                    }
            }
            if !failure.isEmpty {Label(failure,systemImage:"exclamationmark.triangle.fill").foregroundStyle(.red)}
        }
        .task(id:provider) {
            let source = provider
            state = .checking
            let result = await Task.detached {source.keyState()}.value
            if !Task.isCancelled {state = result}
        }
    }
}
