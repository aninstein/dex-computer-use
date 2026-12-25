import AVFoundation
import Security
import SwiftUI

enum Doubao {
    static let speaker = "zh_female_vv_uranus_bigtts"
    static let purchase = URL(string:"https://console.volcengine.com/speech/new/purchase?ResourceID=volc.speech.mt&projectName=default")!
    static let keys = URL(string:"https://console.volcengine.com/speech/new/setting/apikeys?ResourceID=volc.seedicl.default&projectName=default")!
    private static func post(_ path:String, resource:String, payload:JSON, asr:Bool) async throws -> Data {
        let key = try SpeechSource.doubao.apiKey()
        var req = URLRequest(url:URL(string:"https://openspeech.bytedance.com/api/v3/"+path)!,timeoutInterval:40)
        req.httpMethod = "POST"
        req.setValue("application/json",forHTTPHeaderField:"Content-Type")
        req.setValue(key,forHTTPHeaderField:"X-Api-Key")
        req.setValue(resource,forHTTPHeaderField:"X-Api-Resource-Id")
        req.setValue(UUID().uuidString,forHTTPHeaderField:"X-Api-Request-Id")
        if asr { req.setValue("-1",forHTTPHeaderField:"X-Api-Sequence") }
        req.httpBody = try JSONSerialization.data(withJSONObject:payload)
        return try await SpeechSource.doubao.send(req)
    }

    static func recognize(_ wave:Data) async throws -> String {
        let body:JSON = ["user":["uid":"openskydive"],"audio":["data":wave.base64EncodedString()],
                         "request":["model_name":"bigmodel"]]
        let data = try await post("auc/bigmodel/recognize/flash",resource:"volc.bigasr.auc_turbo",payload:body,asr:true)
        guard let res = try? JSONSerialization.jsonObject(with:data) as? JSON,
              let result = res["result"] as? JSON, let text = result["text"] as? String,!text.isEmpty
        else { throw Failure("未识别到文字，请检查录音和极速版识别服务。") }
        return text
    }

    static func synthesize(_ text:String) async throws -> Data {
        let voice = sharedDefaults.string(forKey:"speaker") ?? speaker
        let params:JSON = ["text":text,"speaker":voice.isEmpty ? speaker : voice,
                           "audio_params":["format":"mp3","sample_rate":24000] as JSON]
        let data = try await post("tts/unidirectional",resource:"seed-tts-2.0",
                                  payload:["user":["uid":"openskydive"],"req_params":params],asr:false)
        return try decodeAudio(data)
    }

    static func decodeAudio(_ data:Data) throws -> Data {
        var mp3 = Data()
        for line in data.split(separator:10) {
            guard let chunk = try? JSONSerialization.jsonObject(with:line) as? JSON,let code = chunk["code"] as? Int,
                  code == 0 || code == 20000000 else { throw Failure("豆包合成失败，请核对语音服务与音色 ID。") }
            if let audio = chunk["data"] as? String,let bytes = Data(base64Encoded:audio) { mp3.append(bytes) }
            if code == 20000000 && !mp3.isEmpty { return mp3 }
        }
        throw Failure("未收到完整音频。")
    }
}

@MainActor
final class Reader {
    var onActivity:((Controls.Activity)->Void)?
    private let system = AVSpeechSynthesizer()
    private var player:AVAudioPlayer?
    private var request:Task<Void,Never>?
    private var pausedForInput=false
    func listen(_ active:Bool) {
        if active {
            guard !pausedForInput else {return}
            if player?.isPlaying == true {player?.pause();pausedForInput=true}
            else if system.isSpeaking {pausedForInput=system.pauseSpeaking(at:.immediate)}
        } else if pausedForInput {
            pausedForInput=false
            if let player {player.play()} else if system.isPaused {system.continueSpeaking()}
        }
    }
    private var stoppedAt = -Double.infinity
    var recentlySpeaking:Bool {
        pausedForInput || system.isSpeaking || player?.isPlaying == true || ProcessInfo.processInfo.systemUptime-stoppedAt < 0.6
    }
    func stop() {
        if system.isSpeaking || player?.isPlaying == true {stoppedAt=ProcessInfo.processInfo.systemUptime}
        pausedForInput=false
        request?.cancel()
        onActivity?(.idle)
        player?.stop()
        player=nil
        system.stopSpeaking(at:.immediate)
    }
    private func trackPlayback() async {
        guard let onActivity else {return}
        onActivity(.playing)
        repeat {
            do {try await Task.sleep(for:.milliseconds(100))} catch {return}
        } while pausedForInput || system.isSpeaking || player?.isPlaying == true
        if !Task.isCancelled {onActivity(.idle)}
    }
    func speak(_ text:String, failed:@escaping (String)->Void) {
        stop()
        let source = SpeechSource.output
        if source == .system {
            let voice = AVSpeechUtterance(string:text)
            voice.voice = AVSpeechSynthesisVoice(language:"zh-CN")
            system.speak(voice)
            if onActivity != nil {request = Task {if !Task.isCancelled {await trackPlayback()}}}
            return
        }
        guard text.count <= 500 else { failed("云端朗读限 500 字，可切回系统朗读。"); return }
        onActivity?(.preparing)
        request = Task {
            do {
                let data = try await source.synthesize(text)
                try Task.checkCancellation()
                player = try AVAudioPlayer(data:data)
                guard player?.play() == true else {throw Failure("无法播放音频。")}
                await trackPlayback()
            } catch {
                if !Task.isCancelled {onActivity?(.idle);failed(error.localizedDescription)}
            }
        }
    }
}
