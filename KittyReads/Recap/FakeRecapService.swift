import Foundation

/// For tests and the simulator demo. No server calls and no Sarvam credits.
actor FakeRecapService: RecapService {
    private var saved: [MeetingRecap]
    private var startResult: Result<StartedMeeting, Error>
    /// Each check takes the next state; the last one repeats.
    private var states: [Result<MeetingState, Error>]
    /// Each make-recap call takes the next result; the last one repeats.
    private var made: [Result<MadeRecap, Error>]
    private let delay: Duration
    private(set) var startCount = 0
    private(set) var checkCount = 0
    private(set) var sentNames: [[String: String]] = []
    private(set) var sentChapters: [Int] = []
    private var listError: Error?

    init(
        recaps: [MeetingRecap] = [],
        start: Result<StartedMeeting, Error> = .success(StartedMeeting(meetingId: "meeting-1", seconds: 46)),
        states: [Result<MeetingState, Error>] = [.success(.heard(FakeRecapService.heard))],
        made: [Result<MadeRecap, Error>] = [.success(FakeRecapService.made)],
        listError: Error? = nil,
        delay: Duration = .zero
    ) {
        saved = recaps
        startResult = start
        self.states = states
        self.made = made
        self.listError = listError
        self.delay = delay
    }

    func setListError(_ error: Error?) { listError = error }
    func setStart(_ result: Result<StartedMeeting, Error>) { startResult = result }
    func setStates(_ results: [Result<MeetingState, Error>]) { states = results }
    func setMade(_ results: [Result<MadeRecap, Error>]) { made = results }

    func recaps(in clubID: UUID) async throws -> [MeetingRecap] {
        if let listError { throw listError }
        return saved.filter { $0.clubID == clubID }.sorted { $0.createdAt > $1.createdAt }
    }

    func startMeeting(audio: Data) async throws -> StartedMeeting {
        try await wait()
        startCount += 1
        return try startResult.get()
    }

    func checkMeeting(_ meetingID: String) async throws -> MeetingState {
        try await wait()
        checkCount += 1
        return try next(&states).get()
    }

    func makeRecap(meetingID: String, clubID: UUID, chapter: Int, names: [String: String]) async throws -> MadeRecap {
        try await wait()
        sentNames.append(names)
        sentChapters.append(chapter)
        let recap = try next(&made).get()
        saved.append(MeetingRecap(id: recap.recapId, clubID: clubID, chapter: chapter, summary: recap.summary,
                                  people: recap.people, createdAt: .now))
        return recap
    }

    private func wait() async throws {
        if delay > .zero { try await Task.sleep(for: delay) }
    }

    private func next<T>(_ queue: inout [T]) -> T {
        let first = queue[0]
        if queue.count > 1 { queue.removeFirst() }
        return first
    }

    // MARK: Samples

    /// Three voices, mostly Hinglish, like the drawings.
    static let heard = HeardMeeting(language: "hi-IN", speakers: ["0", "1", "2"], lines: [
        MeetingLine(speaker: "0", text: "Barrymore bura nahi hai. Woh bas Selden ko bacha raha tha.", start: 0.4, end: 4.6),
        MeetingLine(speaker: "1", text: "Moor par hound ki awaaz wala hissa sabse darawna tha!", start: 4.9, end: 8.8),
        MeetingLine(speaker: "2", text: "Tor wala aadmi kaun hai? Chapter 12 ke baad phir milte hain.", start: 9.1, end: 13.0),
        MeetingLine(speaker: "0", text: "Haan, dekhte hain.", start: 13.2, end: 14.4),
    ])

    static let made = MadeRecap(
        recapId: 9001,
        language: "hi-IN",
        summary: "Is baar Chapter 9 tak ki baat hui. Sabko Barrymore ka raaz mazedaar laga. Tor wale ajnabi par sabke andaaze alag the.",
        people: [
            RecapPerson(name: "Ritu", points: ["Barrymore bura nahi hai.", "Woh bas Selden ko bacha raha tha."]),
            RecapPerson(name: "Neha", points: ["Moor par hound ki awaaz wala hissa sabse darawna tha!"]),
            RecapPerson(name: "Asha", points: ["Tor wala aadmi kaun hai?", "Chapter 12 ke baad phir milte hain."]),
        ]
    )
}
