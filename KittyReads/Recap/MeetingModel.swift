import Foundation
import Observation
import OSLog

/// Why a recap isn't here yet, in the words the screen shows (DESIGN.md, Meeting recap).
nonisolated enum MeetingFailure: Equatable, Sendable {
    /// "That didn't work. Your recording is still on this phone." with "Try again".
    case didntWork
    /// "No internet. Your recording will wait on this phone." with "Try again".
    case noInternet
    /// The daily limit strip. The recording waits on the phone until tomorrow.
    case dailyLimit
    /// Nobody could be heard. Only throwing it away is left.
    case nothingHeard
}

/// One meeting, from recording to its recap: Record, making the recap, Names, Recap.
///
/// The recording stays on the phone until the recap is ready, so leaving at any point
/// after Record keeps it, and the Recaps tab offers "Finish the recap".
@MainActor
@Observable
final class MeetingModel {
    enum Phase: Equatable {
        case recording
        /// Sending the recording, waiting for Sarvam, or making the recap. Still paper shapes.
        case making
        case failed(MeetingFailure)
        /// One voice at a time: "Who is this?"
        case naming
        case done(MeetingRecap)
        /// Thrown away. The screen goes back to the Recaps tab.
        case gone
    }

    let room: ClubRoom
    private(set) var phase: Phase
    /// The waiting recording. Nil only while recording.
    private(set) var meeting: PendingMeeting?
    /// How long it has recorded so far.
    private(set) var elapsed: TimeInterval = 0
    /// The voice on screen in Names, from 0.
    private(set) var voiceIndex = 0
    /// "See the recap" was tapped, and make-recap is running.
    private(set) var isSavingNames = false
    private(set) var isListening = false
    /// Set from the phone's network status.
    var isOnline = true

    private let id: UUID
    private var recordedAt = Date.now
    private let service: any RecapService
    private let store: RecapStore
    private let recorder: any MeetingRecorder
    private let player: any ClipPlayer
    private let limit: RecapLimit
    private var listenTask: Task<Void, Never>?
    private var storeTask: Task<Void, Never>?

    nonisolated private static let log = Logger(subsystem: "app.kittyreads.bookclub", category: "Recap")

    /// A new meeting. Call `startRecording()` next.
    init(room: ClubRoom, service: any RecapService, store: RecapStore,
         recorder: any MeetingRecorder, player: any ClipPlayer, limit: RecapLimit) {
        self.room = room
        self.service = service
        self.store = store
        self.recorder = recorder
        self.player = player
        self.limit = limit
        id = UUID()
        phase = .recording
    }

    /// "Finish the recap": opens where the reader left, making the recap or Names.
    init(resuming meeting: PendingMeeting, room: ClubRoom, service: any RecapService, store: RecapStore,
         recorder: any MeetingRecorder, player: any ClipPlayer, limit: RecapLimit) {
        self.room = room
        self.service = service
        self.store = store
        self.recorder = recorder
        self.player = player
        self.limit = limit
        self.meeting = meeting
        id = meeting.id
        recordedAt = meeting.recordedAt
        phase = .making
        if let heard = meeting.heard, !meeting.namesDone, !heard.speakers.isEmpty {
            phase = .naming
            // Back on the first voice that has no name yet.
            voiceIndex = heard.speakers.firstIndex { meeting.picks[$0] == nil } ?? heard.speakers.count - 1
        }
    }

    // MARK: Recording

    /// Starts the microphone. Throws when it doesn't start; nothing is kept then.
    func startRecording() async throws {
        try await store.prepareFolder()
        recordedAt = .now
        try await recorder.start(to: store.audioFile(for: id))
        phase = .recording
    }

    var timeLeft: TimeInterval { max(0, RecapRules.longest - elapsed) }
    var recordedPart: Double { min(1, elapsed / RecapRules.longest) }
    /// The server turns away anything under 5 seconds, so Stop waits until then.
    var canStop: Bool { phase == .recording && elapsed >= RecapRules.shortest }

    /// Runs while recording. Stops by itself at the longest length and makes the recap.
    func watchRecording() async {
        while phase == .recording, !Task.isCancelled {
            elapsed = recorder.elapsed
            if elapsed >= Self.stopAt {
                await stop(atLimit: true)
                return
            }
            do {
                try await Task.sleep(for: .milliseconds(250))
            } catch {
                return
            }
        }
    }

    /// "Stop and make the recap".
    func stop() async {
        guard canStop else { return }
        await stop(atLimit: false)
    }

    private func stop(atLimit: Bool) async {
        guard phase == .recording else { return }
        let audio = recorder.stop()
        let seconds = min(RecapRules.longest, max(audio.seconds, elapsed))
        elapsed = seconds
        let meeting = PendingMeeting(
            id: id, clubID: room.club.id, recordedAt: recordedAt, seconds: seconds,
            loudest: audio.loudest, stoppedAtLimit: atLimit
        )
        self.meeting = meeting
        save()
        phase = .making
    }

    /// A little under the server's 10 minutes, so the file is never too long.
    static let stopAt = RecapRules.longest - 1

    // MARK: Making the recap

    /// "Making the recap. …", with "The recording stopped at 10 minutes." in front when it did.
    var makingText: String {
        meeting?.stoppedAtLimit == true ? "\(RecapWords.stoppedAtLimit) \(RecapWords.making)" : RecapWords.making
    }

    /// "Try again".
    func tryAgain() {
        guard case .failed = phase else { return }
        phase = .making
    }

    /// Sends the recording, waits for Sarvam, and opens Names. With the names already given,
    /// makes the recap. The screen runs it while the phase is `.making`.
    func make() async {
        guard phase == .making, var meeting else { return }
        if let heard = meeting.heard {
            if heard.speakers.isEmpty {
                phase = .failed(.nothingHeard)
            } else if meeting.namesDone {
                await makeRecap()
            } else {
                phase = .naming
            }
            return
        }
        // A silent recording is never sent: the server would still count the day's recap.
        if meeting.serverID == nil, meeting.isSilent {
            phase = .failed(.nothingHeard)
            return
        }
        guard isOnline else {
            phase = .failed(.noInternet)
            return
        }
        do {
            if meeting.serverID == nil {
                guard !limit.isReached else {
                    phase = .failed(.dailyLimit)
                    return
                }
                let audio = try await store.audio(for: meeting.id)
                let started = try await service.startMeeting(audio: audio)
                meeting.serverID = started.meetingId
                self.meeting = meeting
                save()
                // The server counted today's recap.
                limit.reached()
            }
            guard let serverID = meeting.serverID else { return }
            while true {
                switch try await service.checkMeeting(serverID) {
                case .hearing:
                    try await Task.sleep(for: RecapRules.checkEvery)
                case .heard(let heard):
                    self.meeting?.heard = heard
                    save()
                    voiceIndex = 0
                    phase = heard.speakers.isEmpty ? .failed(.nothingHeard) : .naming
                    return
                case .done(let made):
                    finish(made)
                    return
                case .failed:
                    // Sarvam couldn't hear it. The server gave the day's recap back.
                    self.meeting?.serverID = nil
                    save()
                    limit.givenBack()
                    phase = .failed(.didntWork)
                    return
                }
            }
        } catch {
            handle(error)
        }
    }

    // MARK: Names

    /// The voices, in the order they first spoke.
    var voices: [String] { meeting?.heard?.speakers ?? [] }
    var voice: String? { voices.indices.contains(voiceIndex) ? voices[voiceIndex] : nil }
    var isLastVoice: Bool { voiceIndex == voices.count - 1 }
    var voiceProgress: Double { voices.isEmpty ? 0 : Double(voiceIndex + 1) / Double(voices.count) }
    var progressText: String { RecapWords.voiceProgress(voiceIndex + 1, of: voices.count) }

    /// "You", then the friends in the order of Members, then "Someone else".
    var choices: [NamePick] {
        [.me] + room.sortedMembers.filter { $0.userID != room.myUserID }.map { .friend($0.userID) } + [.someoneElse]
    }

    var picked: NamePick? { voice.flatMap { meeting?.picks[$0] } }

    /// The name a choice shows.
    func title(of choice: NamePick) -> String {
        switch choice {
        case .me: RecapWords.you
        case .friend(let id): room.members.first { $0.userID == id }?.name ?? "Reader"
        case .someoneElse: RecapWords.someoneElse
        }
    }

    /// The pick can change until the reader moves on. The same friend can be picked for two voices.
    func pick(_ choice: NamePick) {
        guard phase == .naming, !isSavingNames, let voice else { return }
        meeting?.picks[voice] = choice
        save()
    }

    /// "Next voice", or "See the recap" on the last one.
    func next() async {
        guard phase == .naming, picked != nil, !isSavingNames else { return }
        stopListening()
        if isLastVoice {
            meeting?.namesDone = true
            save()
            isSavingNames = true
            defer { isSavingNames = false }
            await makeRecap()
        } else {
            voiceIndex += 1
        }
    }

    /// The back arrow in Names goes back one voice. On the first one it returns true:
    /// the screen leaves, and the meeting waits in the Recaps tab.
    func back() -> Bool {
        stopListening()
        guard phase == .naming, voiceIndex > 0 else { return true }
        voiceIndex -= 1
        return false
    }

    /// Listen plays about 5 seconds of this voice. Tapping again stops it.
    func toggleListen() {
        if listenTask != nil {
            stopListening()
            return
        }
        guard let voice, let clip = meeting?.heard?.listenClip(for: voice) else { return }
        let file = store.audioFile(for: id)
        isListening = true
        listenTask = Task { [weak self, player] in
            do {
                try await player.play(file, from: clip.start, length: clip.length)
            } catch {
                Self.log.error("Listen didn't play: \(error)")
            }
            guard let self, !Task.isCancelled else { return }
            self.isListening = false
            self.listenTask = nil
        }
    }

    func stopListening() {
        listenTask?.cancel()
        listenTask = nil
        isListening = false
    }

    /// The name sent for each voice. "Someone else" becomes "Guest" ("Guest 1", "Guest 2" for more).
    var names: [String: String] {
        guard let meeting else { return [:] }
        let guests = voices.filter { meeting.picks[$0] == .someoneElse }
        var names: [String: String] = [:]
        for voice in voices {
            guard let pick = meeting.picks[voice] else { continue }
            let name: String = switch pick {
            case .me: room.members.first { $0.userID == room.myUserID }?.name ?? "Reader"
            case .friend(let id): room.members.first { $0.userID == id }?.name ?? "Reader"
            case .someoneElse:
                guests.count == 1 ? RecapWords.guest : "\(RecapWords.guest) \((guests.firstIndex(of: voice) ?? 0) + 1)"
            }
            names[voice] = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(RecapRules.longestName))
        }
        return names
    }

    /// The furthest chapter of the friends who spoke. Only "Someone else" voices: my chapter.
    var chapter: Int {
        let picks = meeting.map { Array($0.picks.values) } ?? []
        let chapters = picks.compactMap { pick -> Int? in
            switch pick {
            case .me: room.myChapter
            case .friend(let id): room.members.first { $0.userID == id }?.currentChapter
            case .someoneElse: nil
            }
        }
        return max(1, chapters.max() ?? room.myChapter)
    }

    private func makeRecap() async {
        guard let meeting, let serverID = meeting.serverID else {
            phase = .failed(.didntWork)
            return
        }
        guard isOnline else {
            phase = .failed(.noInternet)
            return
        }
        do {
            let made = try await service.makeRecap(meetingID: serverID, clubID: room.club.id,
                                                   chapter: chapter, names: names)
            finish(made)
        } catch {
            handle(error)
        }
    }

    // MARK: Throwing away

    /// "Throw it away": deletes the recording and goes back to the Recaps tab.
    func throwAway() {
        stopListening()
        if phase == .recording { recorder.cancel() }
        let id = id
        onStore { store in
            do {
                try await store.remove(id)
            } catch {
                Self.log.error("Recording wasn't deleted: \(error)")
            }
        }
        phase = .gone
    }

    /// Before the recap is ready the recording can be thrown away.
    var canThrowAway: Bool {
        switch phase {
        case .recording, .making, .failed, .naming: !isSavingNames
        case .done, .gone: false
        }
    }

    // MARK: Helpers

    private func finish(_ made: MadeRecap) {
        let seconds = Int((meeting?.seconds ?? elapsed).rounded())
        let recap = MeetingRecap(
            id: made.recapId, clubID: room.club.id, chapter: chapter, summary: made.summary,
            people: made.people, createdAt: recordedAt, seconds: seconds
        )
        let id = id
        // The recap is ready: the recording is deleted from the phone.
        onStore { store in
            do {
                try await store.finish(id, recapID: made.recapId, seconds: seconds)
            } catch {
                Self.log.error("Recording wasn't deleted after the recap: \(error)")
            }
        }
        phase = .done(recap)
    }

    private func handle(_ error: Error) {
        // The reader left: the meeting waits, nothing to show.
        if Task.isCancelled || error is CancellationError { return }
        Self.log.error("Recap didn't come: \(error)")
        if let error = error as? RecapServerError {
            if error.isDailyLimit {
                limit.reached()
                phase = .failed(.dailyLimit)
            } else if error.nothingHeard {
                phase = .failed(.nothingHeard)
            } else if error.isGone || error.meetingFailed {
                // It has to be sent again. A meeting that failed for good gave the day's recap back.
                if error.meetingFailed { limit.givenBack() }
                meeting?.serverID = nil
                meeting?.heard = nil
                meeting?.namesDone = false
                save()
                phase = .failed(.didntWork)
            } else {
                phase = .failed(.didntWork)
            }
            return
        }
        phase = AppError.from(error) == .noInternet ? .failed(.noInternet) : .failed(.didntWork)
    }

    private func save() {
        guard let meeting else { return }
        onStore { store in
            do {
                try await store.save(meeting)
            } catch {
                Self.log.error("Meeting wasn't saved: \(error)")
            }
        }
    }

    /// Changes to the files run one after the other, in order, so a late save
    /// never brings back a recording that was just deleted.
    private func onStore(_ change: @escaping @Sendable (RecapStore) async -> Void) {
        let before = storeTask
        let store = store
        storeTask = Task {
            await before?.value
            await change(store)
        }
    }

    /// Waits until every change to the files is done. For tests.
    func filesSettled() async {
        await storeTask?.value
    }
}
