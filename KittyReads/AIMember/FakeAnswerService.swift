import Foundation

/// For previews and tests of the chat. Gives the same answer to every question, or fails.
nonisolated struct FakeAnswerService: AnswerService {
    var result: Result<MemberAnswer, AppError> = .success(FakeAnswerService.sampleAnswer)
    /// Waits this long first, to show the loading state.
    var delay: Duration = .zero

    func answer(_ question: ReaderQuestion, in book: BookIndex) async throws -> MemberAnswer {
        if delay > .zero {
            try await Task.sleep(for: delay)
        }
        return try result.get()
    }

    /// A Hindi answer about Chapter 1 of The Hound of the Baskervilles.
    static let sampleAnswer = MemberAnswer(
        kind: .answer,
        text: "Yeh chhadi Dr. James Mortimer ki thi. Unhone use pichhli raat Holmes ke ghar chhod diya tha.",
        voiceText: "यह छड़ी डॉ. जेम्स मॉर्टिमर की थी। उन्होंने उसे पिछली रात होम्स के घर छोड़ दिया था।",
        language: .hindi,
        quote: AskReply.Quote(chapter: 1, text: "“To James Mortimer, M.R.C.S., from his friends of the C.C.H.,” was engraved upon it, with the date “1884.”"),
        suggestions: ["C.C.H. ka matlab kya hai?", "Watson ne chhadi ke baare mein kya socha?"]
    )

    /// A tiny made-up book, for previews.
    static let sampleBook = BookIndex(BookText(
        title: "The Hound of the Baskervilles",
        author: "Arthur Conan Doyle",
        language: "English",
        chapters: [ChapterText(chapter: 1, text: "Mr. Sherlock Holmes was seated at the breakfast table.")]
    ))
}
