import AVFoundation
import Speech

private enum VoiceIntent {
    static let hints=["Dex","Google Chrome","谷歌浏览器","飞书","计算器","访达","屏幕画板","魔法画板","指针","讲解","圈选"]
}

// Capture starts only on a local button click. No raw audio crosses the pipe.
@MainActor
final class VoiceInput {
    var changed: (String?, String) -> Void = { _,_ in }
    // Capture the provider once per utterance. Never reroute a recording on a preference change.
    private var source = SpeechSource.system
    var transcribe: ((String,Bool) -> Void)?
    var capturing: Bool { engine?.isRunning == true || recordingCloud }
    private let speech = AppleOnDeviceSpeech()
    private let locale = Locale(identifier:"zh-CN")
    private var token: UUID?
    var active: Bool { token != nil }
    private var engine: AVAudioEngine?
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognition: SFSpeechRecognitionTask?
    private var analysis:Task<Void,Never>?
    private var silence: Task<Void, Never>?
    private var timeout: Task<Void, Never>?

    private var recorder: AVAudioRecorder?
    private var upload: Task<Void,Never>?
    var recordingCloud: Bool { recorder != nil }
    func toggle(allowCloud:Bool = true) {
        if let recorder,let token {
            recorder.stop()
            self.recorder = nil
            let wave = try? Data(contentsOf:recorder.url)
            recorder.deleteRecording()
            timeout?.cancel()
            guard let wave, wave.count > 44 else { cancel("录音为空。"); return }
            guard source == SpeechSource.input else {cancel("语音来源已更改，录音已取消。");return}
            changed("正在识别…","")
            upload = Task {
                do {
                    let text = try await source.recognize(wave)
                    guard self.token == token else { return }
                    cancel()
                    transcribe?(text,true)
                } catch { if self.token == token { cancel(error.localizedDescription) } }
            }
            return
        }
        if token != nil { cancel(); return }
        let id = UUID()
        token = id
        source = allowCloud ? SpeechSource.input : .system
        changed("等待授权…", "")
        Task {
            if source != .system {
                let granted = await AVCaptureDevice.requestAccess(for:.audio)
                guard token == id else { return }
                guard granted else { cancel("请在系统设置 → 隐私与安全性中允许麦克风。"); return }
                do {
                    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".wav")
                    let settings:JSON = [AVFormatIDKey:kAudioFormatLinearPCM,AVSampleRateKey:16000,
                                         AVNumberOfChannelsKey:1,AVLinearPCMBitDepthKey:16]
                    recorder = try AVAudioRecorder(url:url,settings:settings)
                    guard recorder?.record(forDuration:30) == true else { cancel("录音失败。"); return }
                    changed(source.title + "录音 · 再点上传，限 30 秒","")
                    timeout = Task {
                        try? await Task.sleep(for:.seconds(30))
                        if !Task.isCancelled && token == id { cancel("已取消超时录音，未上传。") }
                    }
                } catch { cancel("无法录音，请检查麦克风。") }
                return
            }
            if #available(macOS 26, *), SpeechSource.localAnalyzer {
                let granted = await AVCaptureDevice.requestAccess(for:.audio)
                guard token == id else {return}
                guard granted else {cancel("请在系统设置 → 隐私与安全性中允许麦克风。");return}
                await listenLocally(id)
                return
            }
            guard speech.supportsOnDevice(locale) else {
                cancel("请在系统设置的键盘听写中启用普通话并下载本机语音。")
                return
            }
            let allowed = await speech.authorize()
            guard token == id else { return }
            guard allowed else { cancel("请在系统设置 → 隐私与安全性中允许语音识别。"); return }
            let mic = await AVCaptureDevice.requestAccess(for:.audio)
            guard token == id else { return }
            guard mic else { cancel("请在系统设置 → 隐私与安全性中允许麦克风。"); return }
            listen(id)
        }
    }

    @available(macOS 26, *)
    private func listenLocally(_ id:UUID) async {
        let input = AVAudioEngine()
        let node = input.inputNode
        let format = node.outputFormat(forBus:0)
        guard format.sampleRate > 0, format.channelCount > 0 else {cancel("没有可用麦克风。");return}
        do {
            let speech = try await LocalDictation(format:format)
            guard token == id else {return}
            node.installTap(onBus:0,bufferSize:1024,format:format) { buffer,_ in speech.append(buffer) }
            engine = input
            try input.start()
            changed("正在听…","")
            timeout = Task {
                try? await Task.sleep(for:.seconds(30))
                if token == id {cancel("已停止收音，单条语音限 30 秒。")}
            }
            analysis = Task {
                do {
                    let text = try await speech.recognize(contextualStrings:VoiceIntent.hints) { [weak self] text in
                        guard let self, self.token == id, input.isRunning, !text.isEmpty else {return}
                        self.transcribe?(text,false)
                        self.changed(text,"")
                        self.silence?.cancel()
                        self.silence = Task {
                            try? await Task.sleep(for:.milliseconds(1200))
                            guard !Task.isCancelled, self.token == id else {return}
                            input.stop()
                            speech.finish()
                            self.changed("正在识别…","")
                        }
                    }
                    guard token == id else {return}
                    analysis = nil
                    cancel()
                    transcribe?(text,true)
                } catch {if token == id {cancel(error.localizedDescription)}}
            }
        } catch {if token == id {cancel(error.localizedDescription)}}
    }

    private func listen(_ id: UUID) {
        guard let service = SFSpeechRecognizer(locale:locale), service.supportsOnDeviceRecognition, service.isAvailable
        else { cancel("本机普通话识别暂不可用，请检查听写语言。"); return }
        recognizer = service
        let input = AVAudioEngine()
        let node = input.inputNode
        let format = node.outputFormat(forBus:0)
        guard format.sampleRate > 0, format.channelCount > 0 else { cancel("没有可用麦克风。"); return }
        let stream = AppleOnDeviceSpeech.request()
        stream.shouldReportPartialResults = true
        stream.taskHint = .dictation
        stream.contextualStrings = VoiceIntent.hints
        request = stream
        node.installTap(onBus:0,bufferSize:1024,format:format) { buffer,_ in stream.append(buffer) }
        engine = input
        do { try input.start() } catch { cancel("无法启动麦克风，请检查输入设备。"); return }
        changed("请说话，停顿后提交…","")
        recognition = service.recognitionTask(with:stream) { [weak self] result,error in
            let text = result?.bestTranscription.formattedString ?? ""
            let final = result?.isFinal == true
            Task { @MainActor in
                guard let self, self.token == id else { return }
                if error != nil { self.cancel("未识别到指令，请检查麦克风和普通话听写。"); return }
                guard !text.isEmpty else { if final { self.cancel("没有听清，请再试一次。") }; return }
                self.transcribe?(text,false)
                self.changed(text, "")
                self.silence?.cancel()
                self.silence = Task {
                    if !final {
                        try? await Task.sleep(for:.milliseconds(1200))
                        guard !Task.isCancelled, self.token == id else {return}
                        if self.transcribe != nil {
                            // Flush recognition and wait for a final result. Never send a partial hypothesis.
                            self.engine?.stop()
                            self.request?.endAudio()
                            self.changed(nil,"")
                            return
                        }
                    }
                    guard !Task.isCancelled, self.token == id else { return }
                    self.cancel()
                    self.transcribe?(text,true)
                }
            }
        }
        timeout = Task {
            try? await Task.sleep(for:.seconds(30))
            if token == id { cancel("已停止收音，单条语音限 30 秒。") }
        }
    }

    func cancel(_ message: String = "") {
        token = nil
        analysis?.cancel()
        analysis = nil
        upload?.cancel()
        upload = nil
        recorder?.stop()
        recorder?.deleteRecording()
        recorder = nil
        silence?.cancel()
        timeout?.cancel()
        engine?.stop()
        engine?.inputNode.removeTap(onBus:0)
        engine = nil
        request?.endAudio()
        recognition?.cancel()
        recognition = nil
        request = nil
        recognizer = nil
        changed(nil,message)
    }
}
