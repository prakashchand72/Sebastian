import Foundation
import Speech
import AVFoundation

/// On-device speech-to-text. Never leaves the machine.
final class SpeechRecognizer {
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private let audioEngine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private(set) var isRecording = false
    private var finalCompletion: ((String?) -> Void)?
    private var lastTranscript = ""

    func requestPermissions(completion: @escaping (Bool) -> Void) {
        SFSpeechRecognizer.requestAuthorization { authStatus in
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                DispatchQueue.main.async {
                    completion(authStatus == .authorized && granted)
                }
            }
        }
    }

    func start() {
        guard !isRecording, let recognizer = recognizer, recognizer.isAvailable else { return }
        isRecording = true
        lastTranscript = ""

        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition {
            req.requiresOnDeviceRecognition = true
        }
        // Bias recognition toward app names and command verbs so "open Spotify"
        // doesn't get mis-transcribed as something homophonic.
        req.contextualStrings = Self.contextualVocabulary()
        request = req

        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak req] buffer, _ in
            req?.append(buffer)
        }

        audioEngine.prepare()
        do {
            try audioEngine.start()
        } catch {
            isRecording = false
            return
        }

        task = recognizer.recognitionTask(with: req) { [weak self] result, error in
            guard let self = self else { return }
            if let result = result {
                self.lastTranscript = result.bestTranscription.formattedString
                if result.isFinal {
                    self.finalCompletion?(self.lastTranscript)
                    self.finalCompletion = nil
                }
            }
            if error != nil {
                self.finalCompletion?(self.lastTranscript.isEmpty ? nil : self.lastTranscript)
                self.finalCompletion = nil
            }
        }
    }

    private static func contextualVocabulary() -> [String] {
        let verbs = ["open", "launch", "start", "quit", "close", "search", "google"]
        return verbs + InstalledApps.allNames
    }

    func stop(completion: @escaping (String?) -> Void) {
        guard isRecording else { completion(nil); return }
        isRecording = false
        finalCompletion = completion
        audioEngine.stop()
        audioEngine.inputNode.removeTap(onBus: 0)
        request?.endAudio()

        // Safety net: if the recognizer never reports isFinal (e.g. silence),
        // fall back to whatever partial transcript we have.
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self = self, let pending = self.finalCompletion else { return }
            self.finalCompletion = nil
            pending(self.lastTranscript.isEmpty ? nil : self.lastTranscript)
        }
    }
}
