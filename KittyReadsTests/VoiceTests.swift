import Foundation
import Synchronization
import Testing
@testable import KittyReads

/// Tickets 5.1 (talk to the AI member) and 5.2 (listen to answers).
/// Everything runs with fakes: no microphone, no speaker, no server, no Sarvam calls.
@MainActor
struct VoiceTests {
    private let folder = URL.temporaryDirectory.appending(path: "VoiceTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let defaults = UserDefaults(suiteName: "VoiceTests-\(UUID().uuidString)") ?? .standard
    private let clock = VoiceClock()

    private func chat(
        members: [AIMember] = AIMember.members(count: 3),
        answers: any AnswerService = VoiceSpyAnswers(),
        voice: FakeVoiceService = FakeVoiceService(),
        recorder: FakeVoiceRecorder = FakeVoiceRecorder(),
        player: FakeVoicePlayer = FakeVoicePlayer()
    ) -> ChatModel {
        ChatModel(
            book: FakeBookOpener.sampleBook,
            members: members,
            reachedChapter: 2,
            chapterCount: 15,
            answers: answers,
            loadIndex: { _ in FakeAnswerService.sampleBook },
            store: ChatStore(folder: folder.appending(path: "chats")),
            dailyLimit: DailyLimit(defaults: defaults),
            voice: voice,
            recorder: recorder,
            player: player,
            voiceCache: VoiceCache(folder: folder.appending(path: "voices"))
        )
    }

    /// Holds the talk bar for `seconds`, then lets go.
    private func hold(_ model: ChatModel, for seconds: TimeInterval = 1) async {
        model.talkPressed()
        try? await Task.sleep(for: .seconds(seconds))
        model.talkReleased(inside: true)
    }

    /// Asks a typed question and waits for its answer.
    private func askTyped(_ model: ChatModel, _ text: String = "Kya hua?") async {
        model.show(.type)
        model.type(text)
        model.send()
        await model.settled()
    }

    // MARK: 5.1 "Done when": tap or hold to talk, and the AI member answers what you said

    @Test func holdingAndLettingGoAsksWhatWasSaid() async {
        let answers = VoiceSpyAnswers()
        let voice = FakeVoiceService()
        let model = chat(answers: answers, voice: voice)
        await model.load()
        #expect(model.talkBar == .ready)

        model.talkPressed()
        #expect(model.talkBar == .holding)
        try? await Task.sleep(for: .seconds(TalkModel.holdTime + 0.1))
        model.talkReleased(inside: true)
        #expect(model.talkBar == .sending)

        await model.talk.settled()
        await model.settled()
        #expect(voice.hearCount == 1)
        #expect(model.entries.map(\.question) == ["Mortimer ki chhadi par kya likha tha?"])
        #expect(model.entries[0].answer == FakeAnswerService.sampleAnswer)
        // The language Saaras found goes on, so the answer comes in it.
        #expect(answers.questions.first?.spokenLanguage == .hindi)
        #expect(model.talkBar == .ready)
    }

    @Test func aTapKeepsListeningAndTheNextTapSends() async {
        let voice = FakeVoiceService()
        let recorder = FakeVoiceRecorder()
        let model = chat(voice: voice, recorder: recorder)
        await model.load()

        model.talkPressed()
        model.talkReleased(inside: true) // a quick tap
        await model.talk.started()
        #expect(model.talkBar == .tapped)
        #expect(recorder.isRecording)
        #expect(voice.hearCount == 0)

        model.talkPressed()
        model.talkReleased(inside: true)
        await model.talk.settled()
        await model.settled()
        #expect(voice.hearCount == 1)
        #expect(model.entries.count == 1)
    }

    @Test func voiceOverTapsStartAndSend() async {
        let voice = FakeVoiceService()
        let model = chat(voice: voice)
        await model.load()

        model.talkTapped()
        #expect(model.talkBar == .tapped)
        await model.talk.started()
        model.talkTapped()
        await model.talk.settled()
        #expect(voice.hearCount == 1)
    }

    @Test func theXThrowsTheRecordingAway() async {
        let voice = FakeVoiceService()
        let recorder = FakeVoiceRecorder()
        let model = chat(voice: voice, recorder: recorder)
        await model.load()

        model.talkTapped()
        await model.talk.started()
        model.cancelTalking()
        #expect(model.talkBar == .ready)
        #expect(recorder.cancelCount == 1)
        #expect(voice.hearCount == 0)
        #expect(model.entries.isEmpty)
    }

    /// The microphone starts away from the main thread (ticket 5.5), so it is on a moment after the tap.
    @Test func sendingBeforeTheMicHasStartedSendsNothing() async {
        let voice = FakeVoiceService()
        let recorder = FakeVoiceRecorder()
        let model = chat(voice: voice, recorder: recorder)
        await model.load()

        model.talkTapped()
        model.talkTapped()
        #expect(model.note == .heardNothing)
        #expect(model.talkBar == .ready)
        await model.talk.started()
        #expect(!recorder.isRecording)
        #expect(voice.hearCount == 0)
    }

    @Test func throwingAwayWhileTheMicStartsLeavesItOff() async {
        let voice = FakeVoiceService()
        let recorder = FakeVoiceRecorder()
        let model = chat(voice: voice, recorder: recorder)
        await model.load()
        // The X lands while the microphone gets ready.
        recorder.whileStarting = { model.cancelTalking() }

        model.talkTapped()
        await model.talk.started()
        #expect(!recorder.isRecording)
        #expect(model.talkBar == .ready)
        // Thrown away, not "That didn't work".
        #expect(model.note == nil)
        #expect(voice.hearCount == 0)
    }

    @Test func aMicThatComesOnJustAsItIsThrownAwayIsTurnedOff() async {
        let voice = FakeVoiceService()
        let recorder = FakeVoiceRecorder()
        recorder.ignoresCancel = true
        let model = chat(voice: voice, recorder: recorder)
        await model.load()
        recorder.whileStarting = { model.cancelTalking() }

        model.talkTapped()
        await model.talk.started()
        #expect(!recorder.isRecording)
        #expect(recorder.cancelCount == 1)
        #expect(model.talkBar == .ready)
        #expect(model.note == nil)
        #expect(voice.hearCount == 0)
    }

    @Test func slidingOffTheBarThrowsTheRecordingAway() async {
        let voice = FakeVoiceService()
        let model = chat(voice: voice)
        await model.load()

        model.talkPressed()
        model.talkReleased(inside: false)
        #expect(model.talkBar == .ready)
        #expect(voice.hearCount == 0)
    }

    @Test func recordingStopsBySelfAt30SecondsAndIsSent() async {
        let voice = FakeVoiceService()
        let recorder = FakeVoiceRecorder()
        let waited = Mutex<[TimeInterval]>([])
        let talk = TalkModel(recorder: recorder, voice: voice, sleep: { seconds in
            waited.withLock { $0.append(seconds) }
        })
        var heard: [HeardQuestion] = []
        talk.onHeard = { heard.append($0) }

        talk.tap()
        #expect(await eventually { voice.hearCount == 1 })
        await talk.settled()
        #expect(waited.withLock { $0 } == [30])
        #expect(!recorder.isRecording)
        #expect(heard == [FakeVoiceService.sampleQuestion])
    }

    @Test func aQuestionAskedWhileAnAnswerIsOnItsWayWaitsForIt() async {
        let answers = VoiceSpyAnswers(delay: .milliseconds(300))
        let model = chat(answers: answers)
        await model.load()
        model.type("Typed first")
        model.send()
        #expect(model.isThinking)
        // The talk bar still works, as drawn.
        #expect(model.talkBar == .ready)

        model.talkTapped()
        await model.talk.started()
        model.talkTapped()
        await model.talk.settled()
        await model.settled()
        #expect(model.entries.map(\.question) == ["Typed first", "Mortimer ki chhadi par kya likha tha?"])
        #expect(model.entries.allSatisfy { $0.answer != nil })
    }

    @Test func aSelectedLineGoesWithTheSpokenQuestion() async {
        let answers = VoiceSpyAnswers()
        let model = chat(answers: answers)
        await model.load()
        let line = BookPassage(chapter: 1, text: "Mr. Sherlock Holmes was seated at the breakfast table.")
        model.quotedLine = line

        model.talkTapped()
        await model.talk.started()
        model.talkTapped()
        await model.talk.settled()
        await model.settled()
        #expect(model.entries.first?.line == line)
        #expect(answers.questions.first?.selectedLine == line)
        #expect(model.quotedLine == nil)
    }

    @Test func tryAgainKeepsTheSpokenLanguage() async {
        let answers = VoiceSpyAnswers(results: [.failure(.server(status: 503)), .success(FakeAnswerService.sampleAnswer)])
        let model = chat(answers: answers)
        await model.load()

        model.talkTapped()
        await model.talk.started()
        model.talkTapped()
        await model.talk.settled()
        await model.settled()
        let id = model.entries[0].id
        #expect(model.problem(for: model.entries[0]) == .didntWork(canRetry: true))

        model.retry(id)
        await model.settled()
        #expect(answers.questions.map(\.spokenLanguage) == [.hindi, .hindi])
        #expect(model.entries[0].answer != nil)
    }

    @Test func aSpokenQuestionIsSavedWithItsLanguage() throws {
        let entry = ChatEntry(question: "Kya hua?", spokenLanguage: .tamil, status: .answered(FakeAnswerService.sampleAnswer))
        let decoded = try JSONDecoder().decode(ChatEntry.self, from: JSONEncoder().encode(entry))
        #expect(decoded == entry)
        // Chats saved before 5.1 have no language and still open.
        let old = #"{"id":"\#(UUID().uuidString)","question":"Q"}"#
        #expect(try JSONDecoder().decode(ChatEntry.self, from: Data(old.utf8)).spokenLanguage == nil)
    }

    // MARK: Ask for the microphone only on the first tap; without it, typing still works

    @Test func onlyTheFirstTapAsksForTheMicrophone() async {
        let recorder = FakeVoiceRecorder(permission: .notAsked, allows: true)
        let model = chat(recorder: recorder)
        await model.load()
        #expect(recorder.askCount == 0)
        #expect(model.talkBar == .ready)

        model.talkPressed()
        model.talkReleased(inside: true)
        #expect(await eventually { model.talk.permission == .allowed })
        #expect(recorder.askCount == 1)
        // The tap that asked doesn't record. The next one does, with no second question.
        #expect(!recorder.isRecording)
        #expect(model.talkBar == .ready)

        model.talkTapped()
        await model.talk.started()
        #expect(recorder.isRecording)
        #expect(recorder.askCount == 1)
    }

    @Test func sayingNoTurnsTheTalkBarOffAndTypingStillWorks() async {
        let recorder = FakeVoiceRecorder(permission: .notAsked, allows: false)
        let model = chat(recorder: recorder)
        await model.load()

        model.talkTapped()
        #expect(await eventually { model.talkBar == .micOff })
        #expect(model.note == .micOff)
        model.talkTapped()
        #expect(!recorder.isRecording)
        #expect(recorder.askCount == 1)

        // Typing: the mic note goes, and questions work.
        model.show(.type)
        #expect(model.note == nil)
        await askTyped(model)
        #expect(model.entries.first?.answer != nil)
    }

    @Test func aMicTurnedOffBeforeShowsTheNoteAtOnce() async {
        let model = chat(recorder: FakeVoiceRecorder(permission: .denied, allows: false))
        await model.load()
        #expect(model.talkBar == .micOff)
        #expect(model.note == .micOff)
    }

    @Test func turningTheMicOnInSettingsWorksOnReturn() async {
        let recorder = FakeVoiceRecorder(permission: .denied, allows: false)
        let model = chat(recorder: recorder)
        await model.load()
        recorder.permission = .allowed
        model.talk.refreshPermission()
        #expect(model.talkBar == .ready)
        #expect(model.note == nil)
    }

    // MARK: Heard nothing, errors, no internet, daily limit

    @Test func aQuietRecordingIsNeverSent() async {
        let voice = FakeVoiceService()
        let model = chat(voice: voice, recorder: FakeVoiceRecorder(recording: FakeVoiceRecorder.quiet))
        await model.load()

        model.talkTapped()
        await model.talk.started()
        model.talkTapped()
        #expect(model.note == .heardNothing)
        #expect(model.talkBar == .ready)
        #expect(voice.hearCount == 0)
    }

    @Test func aVeryShortRecordingIsNeverSent() async {
        let voice = FakeVoiceService()
        let short = VoiceRecording(audio: Data("x".utf8), duration: 0.2, loudest: -10)
        let model = chat(voice: voice, recorder: FakeVoiceRecorder(recording: short))
        await model.load()

        model.talkTapped()
        await model.talk.started()
        model.talkTapped()
        #expect(model.note == .heardNothing)
        #expect(voice.hearCount == 0)
    }

    @Test func whenSaarasHearsNothingTheNoteSaysSo() async {
        let voice = FakeVoiceService(heard: .success(HeardQuestion(text: " ", language: nil)))
        let model = chat(voice: voice)
        await model.load()

        model.talkTapped()
        await model.talk.started()
        model.talkTapped()
        await model.talk.settled()
        #expect(model.note == .heardNothing)
        #expect(model.entries.isEmpty)

        // The next try clears the note.
        model.talkTapped()
        #expect(model.note == nil)
    }

    @Test func aServerErrorShowsANoteAndTheBarIsReadyAgain() async {
        let model = chat(voice: FakeVoiceService(heard: .failure(.server(status: 500))))
        await model.load()

        model.talkTapped()
        await model.talk.started()
        model.talkTapped()
        await model.talk.settled()
        #expect(model.note == .talkDidntWork)
        #expect(model.talkBar == .ready)
        #expect(model.entries.isEmpty)
    }

    @Test func aMicThatDoesntStartShowsANote() async {
        let recorder = FakeVoiceRecorder()
        recorder.startError = .other("busy")
        let model = chat(recorder: recorder)
        await model.load()

        model.talkPressed()
        await model.talk.started()
        #expect(model.talkBar == .ready)
        #expect(model.note == .talkDidntWork)
    }

    @Test func theDailyLimitTurnsTalkingOff() async {
        let model = chat(voice: FakeVoiceService(heard: .failure(.server(status: 429))))
        await model.load()

        model.talkTapped()
        await model.talk.started()
        model.talkTapped()
        await model.talk.settled()
        #expect(model.talkBar == .dailyLimit)
        #expect(model.note == .dailyLimit)
        #expect(!model.canAsk)
    }

    @Test func withNoInternetTheTalkBarIsOff() async {
        let recorder = FakeVoiceRecorder()
        let model = chat(recorder: recorder)
        await model.load()
        model.isOnline = false

        #expect(model.talkBar == .offline)
        #expect(model.note == .offline)
        model.talkPressed()
        await model.talk.started()
        #expect(!recorder.isRecording)

        model.isOnline = true
        #expect(model.talkBar == .ready)
    }

    @Test func leavingTheChatThrowsTheRecordingAway() async {
        let recorder = FakeVoiceRecorder()
        let model = chat(recorder: recorder)
        await model.load()
        model.talkTapped()
        await model.talk.started()
        model.pause()
        #expect(!recorder.isRecording)
        #expect(model.talkBar == .ready)
    }

    @Test func theKeyboardButtonOpensTypingAndStopsRecording() async {
        let recorder = FakeVoiceRecorder()
        let model = chat(recorder: recorder)
        await model.load()
        model.talkTapped()
        await model.talk.started()
        model.show(.type)
        #expect(model.inputMode == .type)
        #expect(!recorder.isRecording)
    }

    // MARK: 5.2 "Done when": Listen plays the answer in the language you asked in

    @Test func listenReadsTheOwnScriptCopyInTheMembersVoice() async {
        let voice = FakeVoiceService()
        let player = FakeVoicePlayer()
        let model = chat(voice: voice, player: player)
        await model.load()
        await askTyped(model)
        let entry = model.entries[0]
        #expect(model.listenState(of: entry) == .ready)

        model.listen(to: entry)
        #expect(model.listenState(of: entry) == .loading)
        #expect(await eventually { model.listenState(of: entry) == .playing })
        #expect(model.isSpeaking)
        #expect(voice.speaks == [.init(text: FakeAnswerService.sampleAnswer.voiceText, language: .hindi, voice: .ishita)])
        #expect(player.played.count == 1)

        player.finish()
        await model.listen.settled()
        #expect(model.listenState(of: entry) == .ready)
        #expect(!model.isSpeaking)
    }

    @Test func eachMemberHasItsOwnVoice() async {
        #expect(AIMember.margo.voice == .ishita)
        #expect(AIMember.quill.voice == .shubh)
        #expect(AIMember.paige.voice == .priya)

        let voice = FakeVoiceService()
        let model = chat(voice: voice)
        await model.load()
        model.select(.paige)
        await askTyped(model)
        model.listen(to: model.entries[0])
        #expect(await eventually { voice.speaks.count == 1 })
        #expect(voice.speaks.first?.voice == .priya)
        model.pause()
    }

    @Test func onlyOneAnswerPlaysAtATime() async {
        let player = FakeVoicePlayer()
        let model = chat(player: player)
        await model.load()
        await askTyped(model, "First")
        await askTyped(model, "Second")
        let first = model.entries[0]
        let second = model.entries[1]

        model.listen(to: first)
        #expect(await eventually { model.listenState(of: first) == .playing })
        model.listen(to: second)
        #expect(model.listenState(of: first) == .ready)
        #expect(await eventually { model.listenState(of: second) == .playing })
        #expect(player.played.count == 2)
        #expect(player.isPlaying)
        model.pause()
    }

    @Test func stopStopsTheVoice() async {
        let player = FakeVoicePlayer()
        let model = chat(player: player)
        await model.load()
        await askTyped(model)
        let entry = model.entries[0]

        model.listen(to: entry)
        #expect(await eventually { model.listenState(of: entry) == .playing })
        model.listen(to: entry) // Stop
        #expect(model.listenState(of: entry) == .ready)
        #expect(await eventually { !player.isPlaying })
        #expect(model.voiceProblem(for: entry) == nil)
    }

    @Test func aTapWhileLoadingDoesNothing() async {
        let voice = FakeVoiceService(delay: .milliseconds(200))
        let model = chat(voice: voice)
        await model.load()
        await askTyped(model)
        let entry = model.entries[0]

        model.listen(to: entry)
        model.listen(to: entry)
        #expect(model.listenState(of: entry) == .loading)
        #expect(await eventually { model.listenState(of: entry) == .playing })
        #expect(voice.speaks.count == 1)
        model.pause()
    }

    @Test func theVoiceIsKeptSoAReplayCostsNothing() async {
        let voice = FakeVoiceService()
        let player = FakeVoicePlayer()
        let model = chat(voice: voice, player: player)
        await model.load()
        await askTyped(model)
        let entry = model.entries[0]

        model.listen(to: entry)
        #expect(await eventually { player.isPlaying })
        player.finish()
        await model.listen.settled()

        model.listen(to: entry)
        #expect(await eventually { player.isPlaying })
        #expect(voice.speaks.count == 1)
        #expect(player.played.count == 2)
        model.pause()
    }

    @Test func aVoiceThatFailsShowsTheNoteAndListenComesBack() async {
        let model = chat(voice: FakeVoiceService(spoken: .failure(.server(status: 500))))
        await model.load()
        await askTyped(model)
        let entry = model.entries[0]

        model.listen(to: entry)
        await model.listen.settled()
        #expect(model.voiceProblem(for: entry) == .notWorking)
        #expect(model.listenState(of: entry) == .ready)
        // The answer itself stays.
        #expect(model.entries[0].answer != nil)
    }

    @Test func theDaysVoiceLimitIsNotShownAsBroken() async {
        let model = chat(voice: FakeVoiceService(spoken: .failure(.server(status: 429))))
        await model.load()
        await askTyped(model)
        let entry = model.entries[0]

        model.listen(to: entry)
        await model.listen.settled()
        #expect(model.voiceProblem(for: entry) == .usedUp)
        #expect(model.listenState(of: entry) == .ready)
        // Typed questions still work: the voice limit is not the question limit.
        #expect(model.note == nil)
    }

    @Test func audioThatDoesntPlayShowsTheNote() async {
        let player = FakeVoicePlayer()
        player.playError = .other("bad audio")
        let model = chat(player: player)
        await model.load()
        await askTyped(model)
        let entry = model.entries[0]

        model.listen(to: entry)
        await model.listen.settled()
        #expect(model.voiceProblem(for: entry) == .notWorking)
    }

    @Test func talkingStopsTheVoice() async {
        let player = FakeVoicePlayer()
        let model = chat(player: player)
        await model.load()
        await askTyped(model)
        model.show(.talk)
        let entry = model.entries[0]

        model.listen(to: entry)
        #expect(await eventually { player.isPlaying })
        model.talkPressed()
        #expect(model.listenState(of: entry) == .ready)
        #expect(await eventually { !player.isPlaying })
        model.pause()
    }

    @Test func listenStopsTalking() async {
        let recorder = FakeVoiceRecorder()
        let model = chat(recorder: recorder)
        await model.load()
        await askTyped(model)
        model.show(.talk)
        model.talkTapped()
        await model.talk.started()
        #expect(recorder.isRecording)

        model.listen(to: model.entries[0])
        #expect(!recorder.isRecording)
        model.pause()
    }

    @Test func anotherTabOrLeavingStopsTheVoice() async {
        let player = FakeVoicePlayer()
        let model = chat(player: player)
        await model.load()
        await askTyped(model)
        let entry = model.entries[0]

        model.listen(to: entry)
        #expect(await eventually { player.isPlaying })
        model.select(.quill)
        #expect(await eventually { !player.isPlaying })

        model.select(.margo)
        model.listen(to: entry)
        #expect(await eventually { player.isPlaying })
        model.pause()
        #expect(await eventually { !player.isPlaying })
    }

    // MARK: The server calls

    @Test func hearSendsTheRecordingInBase64() async throws {
        let backend = FakeBackend()
        await backend.setReply(for: "hear-question", data: Data(#"{"text":"Holmes kaun hai?","language":"hi-IN"}"#.utf8))
        let heard = try await ServerVoiceService(server: backend).hear(Data("audio".utf8))
        #expect(heard == HeardQuestion(text: "Holmes kaun hai?", language: .hindi))

        let sent = await backend.sentBodies
        #expect(sent.map(\.function) == ["hear-question"])
        let body = try JSONDecoder().decode([String: String].self, from: sent[0].body)
        #expect(body == ["audio": Data("audio".utf8).base64EncodedString()])
    }

    @Test func aLanguageWeDontSpeakIsNoLanguage() async throws {
        let backend = FakeBackend()
        await backend.setReply(for: "hear-question", data: Data(#"{"text":"Bonjour","language":"fr-FR"}"#.utf8))
        #expect(try await ServerVoiceService(server: backend).hear(Data("a".utf8)).language == nil)
        await backend.setReply(for: "hear-question", data: Data(#"{"text":"","language":null}"#.utf8))
        #expect(try await ServerVoiceService(server: backend).hear(Data("a".utf8)) == HeardQuestion(text: "", language: nil))
    }

    @Test func heardTextNotInEnglishLettersIsABadReply() async {
        let backend = FakeBackend()
        await backend.setReply(for: "hear-question", data: Data(#"{"text":"होम्स कौन है?","language":"hi-IN"}"#.utf8))
        await #expect(throws: AppError.badReply) {
            try await ServerVoiceService(server: backend).hear(Data("a".utf8))
        }
    }

    @Test func aRecordingTooBigIsNeverSent() async {
        let backend = FakeBackend()
        await #expect(throws: AppError.server(status: 413)) {
            try await ServerVoiceService(server: backend).hear(Data(count: ServerLimits.audioBytes + 1))
        }
        #expect(await backend.sentBodies.isEmpty)
    }

    @Test func speakSendsTheTextLanguageAndVoice() async throws {
        let backend = FakeBackend()
        let mp3 = Data("mp3".utf8)
        await backend.setReply(for: "speak-answer", data: Data(#"{"audio":"\#(mp3.base64EncodedString())"}"#.utf8))
        let audio = try await ServerVoiceService(server: backend).speak("यह छड़ी", language: .hindi, voice: .priya)
        #expect(audio == mp3)

        let sent = await backend.sentBodies
        let body = try JSONDecoder().decode([String: String].self, from: sent[0].body)
        #expect(body == ["text": "यह छड़ी", "language": "hi-IN", "voice": "priya"])
    }

    @Test func audioThatIsntBase64IsABadReply() async {
        let backend = FakeBackend()
        await backend.setReply(for: "speak-answer", data: Data(#"{"audio":"not base64!"}"#.utf8))
        await #expect(throws: AppError.badReply) {
            try await ServerVoiceService(server: backend).speak("Hello", language: .english, voice: .shubh)
        }
    }

    @Test func aLongAnswerIsCutAtTheEndOfASentence() {
        let sentence = "यह एक लंबा वाक्य है। "
        let long = String(repeating: sentence, count: 200)
        let spoken = ServerVoiceService.spokenText(long)
        #expect(spoken.utf16Length <= ServerLimits.voiceText)
        #expect(spoken.hasSuffix("।"))
        #expect(ServerVoiceService.spokenText("  Short.  ") == "Short.")
    }

    @Test func theCacheKeepsEachVoiceApart() throws {
        let cache = VoiceCache(folder: folder.appending(path: "cache"))
        let margo = VoiceCache.key(text: "Namaste", language: .hindi, voice: .ishita)
        let paige = VoiceCache.key(text: "Namaste", language: .hindi, voice: .priya)
        #expect(margo != paige)
        #expect(margo == VoiceCache.key(text: "Namaste", language: .hindi, voice: .ishita))

        #expect(cache.audio(for: margo) == nil)
        try cache.save(Data("mp3".utf8), for: margo)
        #expect(cache.audio(for: margo) == Data("mp3".utf8))
        #expect(cache.audio(for: paige) == nil)
    }
}

/// Lets other tasks run until `condition` is true, for at most about two seconds.
@MainActor
private func eventually(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<400 {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return condition()
}

/// Answers with queued results, the last one repeating, and keeps every question it got.
private nonisolated final class VoiceSpyAnswers: AnswerService {
    private struct State {
        var results: [Result<MemberAnswer, AppError>]
        var questions: [ReaderQuestion] = []
    }

    private let state: Mutex<State>
    private let delay: Duration

    init(results: [Result<MemberAnswer, AppError>] = [.success(FakeAnswerService.sampleAnswer)], delay: Duration = .zero) {
        state = Mutex(State(results: results))
        self.delay = delay
    }

    var questions: [ReaderQuestion] { state.withLock { $0.questions } }

    func answer(_ question: ReaderQuestion, in book: BookIndex) async throws -> MemberAnswer {
        let result = state.withLock { state in
            state.questions.append(question)
            return state.results.count > 1 ? state.results.removeFirst() : state.results[0]
        }
        if delay > .zero { try await Task.sleep(for: delay) }
        return try result.get()
    }
}

private final class VoiceClock: @unchecked Sendable {
    var now = Date(timeIntervalSince1970: 1_798_200_000) // 25 Dec 2026
}
