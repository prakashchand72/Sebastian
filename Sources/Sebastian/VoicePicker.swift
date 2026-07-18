import AVFoundation

/// Picks the most natural voice available on this Mac. Prefers Apple's
/// Premium/Enhanced neural voices (which sound close to ElevenLabs) and Siri
/// voices when installed, falling back to the best default. Users can install
/// a Premium voice in System Settings › Accessibility › Spoken Content ›
/// System Voice › Manage Voices, and Sebastian picks it up automatically.
enum VoicePicker {
    static let best: AVSpeechSynthesisVoice? = {
        let en = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix("en") }
        guard !en.isEmpty else { return nil }

        // Names known to sound good, in rough preference order.
        let preferredNames = ["Ava", "Zoe", "Evan", "Nathan", "Joelle", "Allison",
                              "Susan", "Samantha", "Siri"]

        func score(_ v: AVSpeechSynthesisVoice) -> Int {
            var s = 0
            switch v.quality {
            case .premium:  s += 300
            case .enhanced: s += 200
            default:        s += 0
            }
            if v.identifier.lowercased().contains("siri") { s += 120 }
            if let idx = preferredNames.firstIndex(where: { v.name.localizedCaseInsensitiveContains($0) }) {
                s += (preferredNames.count - idx) * 5
            }
            if v.language == "en-US" { s += 10 }
            return s
        }

        return en.max(by: { score($0) < score($1) })
    }()
}
