import Foundation

/// Languages offered in Settings → Speech. Whisper and Apple's engine both take these codes.
public struct SpeechLanguage: Sendable, Equatable, Identifiable {
    public var code: String
    public var name: String
    public var id: String { code }

    public static let choices: [SpeechLanguage] = [
        .init(code: "en", name: "English"),
        .init(code: "auto", name: "Detect automatically"),
        .init(code: "es", name: "Spanish"),
        .init(code: "fr", name: "French"),
        .init(code: "de", name: "German"),
        .init(code: "it", name: "Italian"),
        .init(code: "pt", name: "Portuguese"),
        .init(code: "nl", name: "Dutch"),
        .init(code: "sv", name: "Swedish"),
        .init(code: "pl", name: "Polish"),
        .init(code: "ru", name: "Russian"),
        .init(code: "uk", name: "Ukrainian"),
        .init(code: "tr", name: "Turkish"),
        .init(code: "ar", name: "Arabic"),
        .init(code: "hi", name: "Hindi"),
        .init(code: "zh", name: "Chinese"),
        .init(code: "ja", name: "Japanese"),
        .init(code: "ko", name: "Korean"),
    ]

    /// Whether a setting other than English needs a model that understands more than English.
    public static func needsMultilingualModel(_ code: String) -> Bool {
        let code = code.trimmingCharacters(in: .whitespaces).lowercased()
        return !(code.isEmpty || code == "en" || code.hasPrefix("en-") || code.hasPrefix("en_"))
    }
}
