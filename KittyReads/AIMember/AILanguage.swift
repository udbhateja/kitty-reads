import Foundation

/// The languages the AI member speaks (SPEC.md).
/// Codes match the server: `supabase/functions/_shared/languages.ts`.
nonisolated enum AILanguage: String, Codable, CaseIterable, Sendable {
    case english = "en-IN"
    case hindi = "hi-IN"
    case bengali = "bn-IN"
    case tamil = "ta-IN"
    case telugu = "te-IN"
    case kannada = "kn-IN"
    case malayalam = "ml-IN"
    case marathi = "mr-IN"
    case gujarati = "gu-IN"
    case punjabi = "pa-IN"
    case odia = "od-IN"

    /// The name in English, like the rest of the app's words.
    var name: String {
        switch self {
        case .english: "English"
        case .hindi: "Hindi"
        case .bengali: "Bengali"
        case .tamil: "Tamil"
        case .telugu: "Telugu"
        case .kannada: "Kannada"
        case .malayalam: "Malayalam"
        case .marathi: "Marathi"
        case .gujarati: "Gujarati"
        case .punjabi: "Punjabi"
        case .odia: "Odia"
        }
    }

    /// The Unicode block of the language's own letters. Nil for English.
    var ownLetters: ClosedRange<UInt32>? {
        switch self {
        case .english: nil
        case .hindi, .marathi: 0x0900...0x097F // Devanagari
        case .bengali: 0x0980...0x09FF
        case .punjabi: 0x0A00...0x0A7F // Gurmukhi
        case .gujarati: 0x0A80...0x0AFF
        case .odia: 0x0B00...0x0B7F
        case .tamil: 0x0B80...0x0BFF
        case .telugu: 0x0C00...0x0C7F
        case .kannada: 0x0C80...0x0CFF
        case .malayalam: 0x0D00...0x0D7F
        }
    }

    /// Same rule as the server: English needs English letters only;
    /// other languages need at least one letter in their own script.
    func isOwnLetters(_ text: String) -> Bool {
        guard let range = ownLetters else { return text.isEnglishLetters }
        return text.unicodeScalars.contains { range.contains($0.value) }
    }
}

nonisolated extension String {
    /// True when every letter is an English (Latin) one. Numbers and signs are fine.
    var isEnglishLetters: Bool {
        unicodeScalars.allSatisfy { scalar in
            guard scalar.properties.isAlphabetic else { return true }
            return switch scalar.value {
            case 0x0000...0x024F, 0x1E00...0x1EFF, 0x2C60...0x2C7F, 0xA720...0xA7FF, 0xFF21...0xFF5A: true
            default: false
            }
        }
    }
}
