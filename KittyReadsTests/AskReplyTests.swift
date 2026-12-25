import Foundation
import Testing
@testable import KittyReads

/// The app's own checks on ask's reply, after the server's checks.
struct AskReplyTests {
    nonisolated private static func reply(
        kind: AskReply.Kind = .answer,
        answer: String = "It was Dr. Mortimer.",
        voiceText: String = "It was Dr. Mortimer.",
        quote: AskReply.Quote? = AskReply.Quote(chapter: 1, text: "To James Mortimer, M.R.C.S."),
        suggestions: [String] = ["Who is Mortimer?", "What is the C.C.H.?"]
    ) -> AskReply {
        AskReply(kind: kind, answer: answer, voiceText: voiceText, quote: quote, suggestions: suggestions)
    }

    @Test func goodReplyPasses() throws {
        try Self.reply().check(readerChapter: 1, language: .english)
        try Self.reply(kind: .notFound, quote: nil, suggestions: []).check(readerChapter: 1, language: .english)
        try Self.reply(kind: .spoiler, quote: nil).check(readerChapter: 1, language: .english)
    }

    @Test func decodesTheServersShape() throws {
        let json = #"{"kind":"not_found","answer":"Couldn't find it.","voiceText":"Couldn't find it.","quote":null,"suggestions":[]}"#
        let decoded = try JSONDecoder().decode(AskReply.self, from: Data(json.utf8))
        #expect(decoded == Self.reply(kind: .notFound, answer: "Couldn't find it.", voiceText: "Couldn't find it.", quote: nil, suggestions: []))
    }

    @Test(arguments: [
        ("answer must use English letters", AskReplyTests.reply(answer: "यह मॉर्टिमर थे।")),
        ("an answer needs a quote", AskReplyTests.reply(quote: nil)),
        ("only an answer has a quote", AskReplyTests.reply(kind: .notFound)),
        ("suggestions must be 2 or none", AskReplyTests.reply(suggestions: ["Who?"])),
        ("answer is empty", AskReplyTests.reply(answer: "  ")),
        ("quote is from a later chapter", AskReplyTests.reply(quote: AskReply.Quote(chapter: 2, text: "Later."))),
    ])
    func badReplyIsTurnedAway(reason: String, reply: AskReply) {
        #expect(throws: ReplyCheckError(reason: reason)) {
            try reply.check(readerChapter: 1, language: .english)
        }
    }

    @Test func voiceIsAtMostTheServersLimit() {
        let fits = String(repeating: "a", count: 999) + "."
        #expect(throws: Never.self) {
            try Self.reply(voiceText: fits).check(readerChapter: 1, language: .english)
        }
        #expect(throws: ReplyCheckError(reason: "voiceText is too long")) {
            try Self.reply(voiceText: "a" + fits).check(readerChapter: 1, language: .english)
        }
    }

    @Test func voiceMustUseTheLanguagesLetters() {
        #expect(throws: ReplyCheckError(reason: "voiceText is not in hi-IN letters")) {
            try Self.reply(answer: "Yeh Mortimer the.", voiceText: "Yeh Mortimer the.").check(readerChapter: 1, language: .hindi)
        }
        #expect(throws: Never.self) {
            try Self.reply(answer: "Yeh Mortimer the.", voiceText: "यह मॉर्टिमर थे।").check(readerChapter: 1, language: .hindi)
        }
    }
}
