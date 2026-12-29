import AVFoundation
import Foundation
import Testing
@testable import KittyReads

/// Ticket 7.2: the meeting recap screens. Everything runs against fakes: no Sarvam calls.

private let me = UUID()
private let asha = UUID()
private let ritu = UUID()

private let club = Club(id: UUID(), name: "Sunday Kitty", inviteCode: "KT7Q4M",
                        bookTitle: "The Hound of the Baskervilles", gutenbergID: 2852, createdAt: .distantPast)

private func member(_ id: UUID, _ name: String, chapter: Int) -> ClubMember {
    ClubMember(userID: id, name: name, currentChapter: chapter, chapterProgress: 0, joinedAt: .distantPast)
}

private func folder() -> URL {
    URL.temporaryDirectory.appending(path: "Recap tests \(UUID().uuidString)", directoryHint: .isDirectory)
}

/// A room with me on Chapter 4, Ritu on 9 and Asha on 2, loaded the way the club screen loads it.
@MainActor
private func loadedRoom(myChapter: Int = 4) async throws -> ClubRoom {
    let service = FakeClubService(myUserID: me, clubs: [club], members: [
        member(me, "Neha", chapter: myChapter),
        member(ritu, "Ritu", chapter: 9),
        member(asha, "Asha", chapter: 2),
    ])
    let room = ClubRoom(club: club, myUserID: me, service: service, cache: ClubCache(folder: folder()))
    let task = Task { await room.open() }
    while await !service.didDeliver {
        try await Task.sleep(for: .milliseconds(10))
    }
    task.cancel()
    await task.value
    return room
}

@MainActor
private func freshLimit() -> RecapLimit {
    RecapLimit(userID: UUID(), defaults: UserDefaults(suiteName: "recap-tests-\(UUID().uuidString)") ?? .standard)
}

@MainActor
private struct Parts {
    let room: ClubRoom
    let service: FakeRecapService
    let store: RecapStore
    let recorder: FakeMeetingRecorder
    let player: FakeClipPlayer
    let limit: RecapLimit

    func meeting() -> MeetingModel {
        MeetingModel(room: room, service: service, store: store, recorder: recorder, player: player, limit: limit)
    }

    func resume(_ pending: PendingMeeting) -> MeetingModel {
        MeetingModel(resuming: pending, room: room, service: service, store: store,
                     recorder: recorder, player: player, limit: limit)
    }

    func tab(network: FakeNetworkStatus = FakeNetworkStatus()) -> RecapsModel {
        RecapsModel(room: room, service: service, store: store, recorder: recorder,
                    player: player, limit: limit, network: network)
    }
}

@MainActor
private func parts(service: FakeRecapService = FakeRecapService(), recorder: FakeMeetingRecorder = FakeMeetingRecorder(),
                   myChapter: Int = 4) async throws -> Parts {
    Parts(room: try await loadedRoom(myChapter: myChapter), service: service, store: RecapStore(folder: folder()),
          recorder: recorder, player: FakeClipPlayer(), limit: freshLimit())
}

/// Records for `seconds` and stops.
@MainActor
private func recorded(_ parts: Parts, seconds: TimeInterval = 46, loudest: Float = -12) async throws -> MeetingModel {
    let model = parts.meeting()
    try await model.startRecording()
    parts.recorder.elapsed = seconds
    parts.recorder.loudest = loudest
    let watch = Task { await model.watchRecording() }
    while model.elapsed < seconds { try await Task.sleep(for: .milliseconds(10)) }
    await model.stop()
    await watch.value
    return model
}

// MARK: - Server shapes

struct RecapShapeTests {
    @Test func checkStatesDecode() throws {
        let decoder = JSONDecoder()
        #expect(try decoder.decode(MeetingState.self, from: Data(#"{"state":"hearing"}"#.utf8)) == .hearing)
        #expect(try decoder.decode(MeetingState.self, from: Data(#"{"state":"failed"}"#.utf8)) == .failed)

        let heard = try decoder.decode(MeetingState.self, from: Data("""
        {"state":"heard","language":"hi-IN","speakers":["1","0"],
         "lines":[{"speaker":"1","text":"Haan","start":0.5,"end":2},{"speaker":"0","text":"Nahi","start":2.1,"end":3.4}]}
        """.utf8))
        guard case .heard(let meeting) = heard else { Issue.record("not heard"); return }
        #expect(meeting.speakers == ["1", "0"])
        #expect(meeting.language == "hi-IN")
        #expect(meeting.lines.count == 2)

        let done = try decoder.decode(MeetingState.self, from: Data("""
        {"state":"done","recap":{"recapId":7,"language":"en-IN","summary":"We met.","people":[{"name":"Asha","points":["Hi."]}]}}
        """.utf8))
        guard case .done(let recap) = done else { Issue.record("not done"); return }
        #expect(recap.recapId == 7)
        #expect(recap.people.first?.name == "Asha")
    }

    @Test func aVoiceWithNoLineIsLeftOut() throws {
        let state = try JSONDecoder().decode(MeetingState.self, from: Data("""
        {"state":"heard","language":null,"speakers":["0","1"],"lines":[{"speaker":"1","text":"Hello","start":0,"end":1}]}
        """.utf8))
        guard case .heard(let meeting) = state else { Issue.record("not heard"); return }
        #expect(meeting.speakers == ["1"])
        #expect(meeting.language == nil)
    }

    @Test func listenPlaysTheLongestLineUpToFiveSeconds() {
        let heard = HeardMeeting(language: nil, speakers: ["0"], lines: [
            MeetingLine(speaker: "0", text: "Hi", start: 1, end: 2),
            MeetingLine(speaker: "0", text: "A long point", start: 10, end: 30),
        ])
        let clip = heard.listenClip(for: "0")
        #expect(clip?.start == 10)
        #expect(clip?.length == RecapRules.listenFor)
        #expect(heard.listenClip(for: "9") == nil)
    }

    @Test func aRecapRowDecodesFromTheTable() throws {
        let row = Data("""
        [{"id":3,"club_id":"\(club.id.uuidString)","chapter":9,"summary":"We met.",
          "speaker_lines":[{"name":"Ritu","points":["One.","Two."]}],"created_at":"2026-12-20T10:00:00Z"}]
        """.utf8)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let recaps = try decoder.decode([MeetingRecap].self, from: row)
        #expect(recaps.first?.chapter == 9)
        #expect(recaps.first?.people.first?.points == ["One.", "Two."])
        #expect(recaps.first?.seconds == nil)
    }
}

// MARK: - A phone call while recording (ticket 5.5)

struct MeetingInterruptionTests {
    private func note(_ type: AVAudioSession.InterruptionType, _ options: AVAudioSession.InterruptionOptions? = nil) -> [AnyHashable: Any] {
        var info: [AnyHashable: Any] = [AVAudioSessionInterruptionTypeKey: type.rawValue]
        if let options { info[AVAudioSessionInterruptionOptionKey] = options.rawValue }
        return info
    }

    @Test func goesOnWhenTheCallEndsAndTheIPhoneSaysItMay() {
        #expect(PhoneMeetingRecorder.resumes(after: note(.ended, .shouldResume)))
    }

    @Test func staysPausedWhenTheIPhoneDoesntSaySo() {
        #expect(!PhoneMeetingRecorder.resumes(after: note(.ended)))
        #expect(!PhoneMeetingRecorder.resumes(after: note(.ended, [])))
    }

    @Test func doesNothingWhenACallBegins() {
        #expect(!PhoneMeetingRecorder.resumes(after: note(.began)))
        #expect(!PhoneMeetingRecorder.resumes(after: nil))
    }
}

// MARK: - The day's recap

@MainActor
struct RecapLimitTests {
    @Test func theLimitIsPerPerson() throws {
        let defaults = try #require(UserDefaults(suiteName: "recap-tests-\(UUID().uuidString)"))
        let me = RecapLimit(userID: UUID(), defaults: defaults)
        let nextGuest = RecapLimit(userID: UUID(), defaults: defaults)

        me.reached()
        #expect(me.isReached)
        #expect(!nextGuest.isReached)

        me.givenBack()
        #expect(!me.isReached)
    }
}

// MARK: - Words

struct RecapWordTests {
    @Test func lengths() {
        #expect(RecapWords.length(46) == "1 minute")
        #expect(RecapWords.length(48 * 60) == "48 minutes")
        #expect(RecapWords.length(65 * 60) == "1 hour 5 minutes")
        #expect(RecapWords.length(120 * 60) == "2 hours")
    }

    @Test func datesHaveAComma() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let date = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 12)))
        #expect(RecapWords.date(date) == "Sunday, 20 December")
    }

    @Test func clockAndTimeLeft() {
        #expect(RecapWords.clock(7 * 60 + 12) == "7:12")
        #expect(RecapWords.clock(10 * 60) == "10:00")
        #expect(RecapWords.clock(5) == "0:05")
        #expect(RecapWords.timeLeft(600) == "10 minutes left")
        #expect(RecapWords.timeLeft(90) == "1 minute 30 seconds left")
        #expect(RecapWords.timeLeft(4.2) == "5 seconds left")
        #expect(RecapWords.spokenClock(47 * 60 + 5) == "Recording. 47 minutes")
    }

    @Test func detailsLeaveOutAnUnknownLength() {
        var recap = MeetingRecap(id: 1, clubID: club.id, chapter: 9, summary: "S.",
                                 people: [RecapPerson(name: "A", points: ["x"]), RecapPerson(name: "B", points: ["y"]),
                                          RecapPerson(name: "C", points: ["z"])],
                                 createdAt: .now)
        #expect(RecapWords.details(recap) == "3 friends")
        recap.seconds = 48 * 60
        #expect(RecapWords.details(recap) == "48 minutes, 3 friends")
    }

    @Test func theAgreeMessageNamesSarvamAndItsCopy() {
        #expect(RecapWords.agreeText.contains("Sarvam AI"))
        #expect(RecapWords.agreeText.contains("keeps a copy"))
    }
}

// MARK: - Recording to recap

@MainActor
struct MeetingFlowTests {
    @Test func stopWaitsFiveSeconds() async throws {
        let parts = try await parts()
        let model = parts.meeting()
        try await model.startRecording()
        parts.recorder.elapsed = 3
        let watch = Task { await model.watchRecording() }
        while model.elapsed < 3 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(!model.canStop)
        await model.stop()
        #expect(model.phase == .recording)
        parts.recorder.elapsed = 6
        while model.elapsed < 6 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(model.canStop)
        await model.stop()
        await watch.value
        #expect(model.phase == .making)
    }

    @Test func itStopsByItselfAtTenMinutes() async throws {
        let parts = try await parts()
        let model = parts.meeting()
        try await model.startRecording()
        parts.recorder.elapsed = RecapRules.longest
        await model.watchRecording()
        #expect(model.phase == .making)
        #expect(model.meeting?.stoppedAtLimit == true)
        #expect(model.makingText.hasPrefix(RecapWords.stoppedAtLimit))
        #expect(!parts.recorder.isRecording)
    }

    @Test func aWholeMeetingGivesARecapWithNames() async throws {
        let parts = try await parts()
        let model = try await recorded(parts)

        await model.make()
        #expect(model.phase == .naming)
        #expect(await parts.service.startCount == 1)
        #expect(parts.limit.isReached)
        #expect(model.voices == ["0", "1", "2"])
        // You, then the friends in the order of Members (furthest first), then Someone else.
        #expect(model.choices == [.me, .friend(ritu), .friend(asha), .someoneElse])

        // Nothing picked: Next does nothing.
        await model.next()
        #expect(model.voiceIndex == 0)

        model.toggleListen()
        model.pick(.friend(ritu))
        await model.next()
        model.pick(.me)
        // Back goes back one voice, and the pick is still there.
        #expect(model.back() == false)
        #expect(model.picked == .friend(ritu))
        await model.next()
        await model.next()
        model.pick(.someoneElse)
        #expect(model.isLastVoice)
        await model.next()

        guard case .done(let recap) = model.phase else { Issue.record("no recap: \(model.phase)"); return }
        #expect(recap.summary == FakeRecapService.made.summary)
        #expect(recap.seconds == 46)
        #expect(await parts.service.sentNames == [["0": "Ritu", "1": "Neha", "2": "Guest"]])
        // The furthest chapter of the friends who spoke: Ritu on 9.
        #expect(await parts.service.sentChapters == [9])
        #expect(recap.chapter == 9)

        // The recording is deleted from the phone, and the length is kept for the recap.
        await model.filesSettled()
        #expect(await parts.store.pending(in: club.id).isEmpty)
        let audio = parts.store.audioFile(for: try #require(model.meeting?.id))
        #expect(!FileManager.default.fileExists(atPath: audio.path(percentEncoded: false)))
        await parts.store.saveRecapsForTest([recap], club: club.id)
        #expect(await parts.store.recaps(in: club.id)?.first?.seconds == 46)
    }

    @Test func twoGuestsGetNumbers() async throws {
        let parts = try await parts()
        let model = try await recorded(parts)
        await model.make()
        model.pick(.someoneElse)
        await model.next()
        model.pick(.me)
        await model.next()
        model.pick(.someoneElse)
        #expect(model.names == ["0": "Guest 1", "1": "Neha", "2": "Guest 2"])
        // Only me and guests: my chapter.
        #expect(model.chapter == 4)
    }

    @Test func aSilentRecordingIsNeverSent() async throws {
        let parts = try await parts()
        let model = try await recorded(parts, loudest: -70)
        await model.make()
        #expect(model.phase == .failed(.nothingHeard))
        #expect(await parts.service.startCount == 0)
        #expect(!parts.limit.isReached)
    }

    @Test func noInternetKeepsTheRecording() async throws {
        let parts = try await parts()
        let model = try await recorded(parts)
        model.isOnline = false
        await model.make()
        #expect(model.phase == .failed(.noInternet))
        #expect(await parts.service.startCount == 0)
        await model.filesSettled()
        #expect(await parts.store.pending(in: club.id).count == 1)

        // Internet back: Try again sends it.
        model.isOnline = true
        model.tryAgain()
        await model.make()
        #expect(model.phase == .naming)
    }

    @Test func theDailyLimitStopsIt() async throws {
        let service = FakeRecapService(start: .failure(RecapServerError(status: 429, code: "user_limit")))
        let parts = try await parts(service: service)
        let model = try await recorded(parts)
        await model.make()
        #expect(model.phase == .failed(.dailyLimit))
        #expect(parts.limit.isReached)
    }

    @Test func aFailedHearingGivesTheRecapBack() async throws {
        let service = FakeRecapService(states: [.success(.hearing), .success(.failed)])
        let parts = try await parts(service: service)
        let model = try await recorded(parts)
        // One check says "hearing": the fake sleeps 10 s between checks, so test the next answer directly.
        await service.setStates([.success(.failed)])
        await model.make()
        #expect(model.phase == .failed(.didntWork))
        #expect(!parts.limit.isReached)
        #expect(model.meeting?.serverID == nil)

        // Try again sends the recording again.
        await service.setStates([.success(.heard(FakeRecapService.heard))])
        model.tryAgain()
        await model.make()
        #expect(model.phase == .naming)
        #expect(await service.startCount == 2)
    }

    @Test func aBusyRecapCanBeTriedAgainWithTheSameNames() async throws {
        let service = FakeRecapService(made: [.failure(RecapServerError(status: 503, code: "ai_busy")), .success(FakeRecapService.made)])
        let parts = try await parts(service: service)
        let model = try await recorded(parts)
        await model.make()
        for _ in model.voices {
            model.pick(.me)
            await model.next()
        }
        #expect(model.phase == .failed(.didntWork))
        model.tryAgain()
        await model.make()
        guard case .done = model.phase else { Issue.record("no recap: \(model.phase)"); return }
        #expect(await service.startCount == 1)
    }

    @Test func throwingAwayDeletesTheRecording() async throws {
        let parts = try await parts()
        let model = parts.meeting()
        try await model.startRecording()
        model.throwAway()
        #expect(model.phase == .gone)
        #expect(!parts.recorder.isRecording)

        let later = try await recorded(parts)
        await later.filesSettled()
        #expect(await parts.store.pending(in: club.id).count == 1)
        later.throwAway()
        await later.filesSettled()
        #expect(await parts.store.pending(in: club.id).isEmpty)
    }

    @Test func finishingOpensWhereTheReaderLeft() async throws {
        let parts = try await parts()
        let model = try await recorded(parts)
        await model.make()
        model.pick(.friend(asha))
        await model.next()
        // Leaving on voice 2: the meeting waits.
        await model.filesSettled()
        let waiting = try #require(await parts.store.pending(in: club.id).first)
        #expect(waiting.picks["0"] == .friend(asha))

        let resumed = parts.resume(waiting)
        #expect(resumed.phase == .naming)
        #expect(resumed.voiceIndex == 1)

        // Not heard yet: it opens on making the recap.
        var notSent = waiting
        notSent.heard = nil
        #expect(parts.resume(notSent).phase == .making)
    }
}

// MARK: - Recaps tab

@MainActor
struct RecapsTabTests {
    @Test func theMicIsAskedForOnlyAfterYes() async throws {
        let recorder = FakeMeetingRecorder(permission: .notAsked)
        let parts = try await parts(recorder: recorder)
        let tab = parts.tab()
        tab.tapRecord()
        #expect(tab.message == .agree)
        #expect(recorder.askCount == 0)
        #expect(!recorder.isRecording)

        await tab.agree()
        #expect(recorder.askCount == 1)
        #expect(recorder.isRecording)
        guard case .meeting = tab.opened else { Issue.record("Record didn't open"); return }
    }

    @Test func noMicTurnsTheRecordBarOff() async throws {
        let recorder = FakeMeetingRecorder(permission: .notAsked, allows: false)
        let parts = try await parts(recorder: recorder)
        let tab = parts.tab()
        tab.tapRecord()
        await tab.agree()
        #expect(tab.micIsOff)
        #expect(!tab.canRecord)
        #expect(tab.opened == nil)
        #expect(!recorder.isRecording)
    }

    @Test func theDailyLimitTurnsTheRecordBarOff() async throws {
        let parts = try await parts()
        parts.limit.reached()
        let tab = parts.tab()
        await tab.load()
        #expect(tab.isDailyLimit)
        #expect(!tab.canRecord)
        tab.tapRecord()
        #expect(tab.message == nil)
    }

    @Test func aFriendBehindGetsTheWarningButIsNeverBlocked() async throws {
        let later = MeetingRecap(id: 1, clubID: club.id, chapter: 9, summary: "S.",
                                 people: [RecapPerson(name: "Ritu", points: ["x"])], createdAt: .now)
        let earlier = MeetingRecap(id: 2, clubID: club.id, chapter: 2, summary: "S.",
                                   people: [RecapPerson(name: "Asha", points: ["x"])], createdAt: .now)
        let parts = try await parts(service: FakeRecapService(recaps: [later, earlier]))
        let tab = parts.tab()
        await tab.load()
        #expect(tab.recaps.count == 2)

        tab.open(earlier)
        #expect(tab.opened == .recap(earlier))
        tab.opened = nil

        tab.open(later)
        #expect(tab.message == .warning(later))
        #expect(tab.opened == nil)
        tab.openAnyway(later)
        #expect(tab.opened == .recap(later))
        #expect(parts.room.myChapter == 4)
    }

    @Test func savedRecapsShowWithNoInternet() async throws {
        let recap = MeetingRecap(id: 1, clubID: club.id, chapter: 2, summary: "S.",
                                 people: [RecapPerson(name: "Asha", points: ["x"])], createdAt: .now)
        let service = FakeRecapService(recaps: [recap])
        let parts = try await parts(service: service)
        await parts.tab().load()

        await service.setListError(AppError.noInternet)
        let offline = parts.tab(network: FakeNetworkStatus(isOnline: false))
        await offline.load()
        #expect(offline.recaps == [recap])
        #expect(offline.isOffline)
        #expect(!offline.isEmpty)
    }

    @Test func emptyOnlyAfterLoading() async throws {
        let parts = try await parts()
        let tab = parts.tab()
        #expect(!tab.isEmpty)
        await tab.load()
        #expect(tab.isEmpty)
    }

    @Test func namesInARecapFindTheirFriends() async throws {
        let room = try await loadedRoom()
        #expect(RecapPeople.tile(for: "Neha", in: room).title == "You")
        #expect(RecapPeople.tile(for: "Ritu", in: room).tile == .friend(name: "Ritu", userID: ritu))
        #expect(RecapPeople.tile(for: "Guest", in: room).tile == .guest(name: "Guest"))
    }
}

private extension RecapStore {
    func saveRecapsForTest(_ recaps: [MeetingRecap], club: UUID) {
        var stripped = recaps
        for index in stripped.indices { stripped[index].seconds = nil }
        try? saveRecaps(stripped, in: club)
    }
}
