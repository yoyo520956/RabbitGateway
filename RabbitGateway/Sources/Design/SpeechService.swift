import Foundation
import Speech
import AVFoundation

// ============================================================================
// 端侧语音：听写（Speech 框架）+ 朗读（AVSpeechSynthesizer）
// 全部在本机完成：不联网、不需要任何 entitlement、免费证书可用。
// 隐私键已在 Info.plist：NSMicrophoneUsageDescription / NSSpeechRecognitionUsageDescription
// ============================================================================

/// 实时听写：把麦克风语音转成文本（流式上屏）
final class DictationService: ObservableObject {
    @Published private(set) var transcript = ""
    @Published private(set) var isRunning = false

    private let audioEngine = AVAudioEngine()
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var onError: (String) -> Void = { _ in }

    static var authorizationStatus: SFSpeechRecognizerAuthorizationStatus {
        SFSpeechRecognizer.authorizationStatus()
    }

    static func requestAuthorization() async -> Bool {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status == .authorized)
            }
        }
    }

    /// 开始听写；interval 内 recognized text 通过 @Published transcript 更新
    func start(locale: Locale = Locale(identifier: "zh-CN"), onError: @escaping (String) -> Void = { _ in }) {
        stop()
        self.onError = onError
        guard let recognizer = SFSpeechRecognizer(locale: locale) else {
            onError("系统不支持该语言识别（\(locale.identifier)）")
            return
        }
        guard recognizer.isAvailable else {
            onError("识别器暂时不可用，请稍后再试")
            return
        }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        recognitionRequest = request

        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            self?.recognitionRequest?.append(buffer)
        }
        audioEngine.prepare()
        do {
            try audioEngine.start()
        } catch {
            onError(error.localizedDescription)
            return
        }
        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            guard let self else { return }
            Task { @MainActor in
                if let result {
                    self.transcript = result.bestTranscription.formattedString
                }
                if let error {
                    self.onError(error.localizedDescription)
                    self.stop()
                }
            }
        }
        isRunning = true
    }

    func stop() {
        if audioEngine.isRunning { audioEngine.stop() }
        audioEngine.inputNode.removeTap(onBus: 0)
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        recognitionRequest = nil
        recognitionTask = nil
        isRunning = false
    }
}

/// 朗读：把模型回复读出来（可选中/英文嗓音、语速）
final class Speaker: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    @Published private(set) var isSpeaking = false

    private let synthesizer = AVSpeechSynthesizer()

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func speak(_ text: String, language: String = "zh-CN", rate: Float = AVSpeechUtteranceDefaultSpeechRate) {
        stop()
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        try? AVAudioSession.sharedInstance().setActive(true)
        let utterance = AVSpeechUtterance(string: text)
        utterance.rate = rate
        utterance.pitchMultiplier = 1.0
        utterance.voice = AVSpeechSynthesisVoice(language: language)
        synthesizer.speak(utterance)
        isSpeaking = true
    }

    func pause() {
        if synthesizer.isSpeaking {
            synthesizer.pauseSpeaking(at: .immediate)
            isSpeaking = false
        }
    }

    func resumeContinue() {
        if !synthesizer.isSpeaking {
            synthesizer.continueSpeaking()
            isSpeaking = true
        }
    }

    func stop() {
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        isSpeaking = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            self.isSpeaking = false
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }
}