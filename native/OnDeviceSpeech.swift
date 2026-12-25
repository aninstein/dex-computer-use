import AVFoundation
import Foundation
import Speech

final class AppleOnDeviceSpeech {
  public func supportsOnDevice(_ locale: Locale) -> Bool {
    SFSpeechRecognizer(locale: locale)?.supportsOnDeviceRecognition ?? false
  }

  public func authorize() async -> Bool {
    switch SFSpeechRecognizer.authorizationStatus() {
    case .authorized: return true
    case .notDetermined:
      return await withCheckedContinuation { c in
        SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) }
      }
    default: return false
    }
  }

  /// Never a server request: on device, final result only.
  public static func request() -> SFSpeechAudioBufferRecognitionRequest {
    let r = SFSpeechAudioBufferRecognitionRequest()
    r.requiresOnDeviceRecognition = true
    r.shouldReportPartialResults = false
    return r
  }

}
