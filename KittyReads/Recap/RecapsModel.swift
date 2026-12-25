import Foundation
import Observation
import OSLog

/// What opens from the Recaps tab.
enum RecapsDestination: Hashable, Identifiable {
    /// Record, making the recap and Names.
    case meeting(MeetingModel)
    case recap(MeetingRecap)

    var id: String {
        switch self {
        case .meeting(let model): "meeting-\(ObjectIdentifier(model).hashValue)"
        case .recap(let recap): "recap-\(recap.id)"
        }
    }

    static func == (a: Self, b: Self) -> Bool { a.id == b.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// The messages from the bottom on the Recaps tab. Each covers the record bar.
enum RecapsMessage: Equatable {
    /// "Does everyone agree?" Nothing is recorded before "Yes, start recording".
    case agree
    /// "This meeting was on Chapter 9", for a friend on an earlier chapter.
    case warning(MeetingRecap)
}

/// The Recaps tab: the club's recaps, my waiting recordings, and the record bar.
///
///   .task { await model.load() }
@MainActor
@Observable
final class RecapsModel {
    let room: ClubRoom
    private(set) var recaps: [MeetingRecap] = []
    /// My recordings that have no recap yet. Only the reader who recorded sees them.
    private(set) var pending: [PendingMeeting] = []
    /// False until the first list is on screen, so "No recaps yet" never flashes.
    private(set) var hasLoaded = false
    private(set) var permission: MicPermission
    /// Today's recap is used.
    private(set) var isDailyLimit = false
    /// The microphone didn't start.
    private(set) var startFailed = false
    var message: RecapsMessage?
    var opened: RecapsDestination?

    private let service: any RecapService
    private let store: RecapStore
    private let recorder: any MeetingRecorder
    private let player: any ClipPlayer
    private let limit: RecapLimit
    private let network: any NetworkStatus

    nonisolated private static let log = Logger(subsystem: "app.kittyreads.bookclub", category: "Recap")

    init(room: ClubRoom, service: any RecapService, store: RecapStore, recorder: any MeetingRecorder,
         player: any ClipPlayer, limit: RecapLimit, network: any NetworkStatus) {
        self.room = room
        self.service = service
        self.store = store
        self.recorder = recorder
        self.player = player
        self.limit = limit
        self.network = network
        permission = recorder.permission
    }

    // MARK: What the tab shows

    var isOffline: Bool { !network.isOnline }
    var micIsOff: Bool { permission == .denied }
    /// The record bar is turned off when the mic is not allowed and at the daily limit.
    var canRecord: Bool { !micIsOff && !isDailyLimit }
    var isEmpty: Bool { hasLoaded && recaps.isEmpty && pending.isEmpty }

    /// "Sunday, 20 December" over "48 minutes, 3 friends".
    func details(of recap: MeetingRecap) -> String { RecapWords.details(recap) }

    /// VoiceOver: "Meeting on Sunday, 20 December. Chapter 9. 48 minutes, 3 friends."
    func spoken(_ recap: MeetingRecap) -> String {
        "Meeting on \(RecapWords.date(recap.createdAt)). Chapter \(recap.chapter). \(RecapWords.details(recap))."
    }

    // MARK: Loading

    /// Shows what is saved on the phone, then the server's list. Runs each time the tab shows.
    func load() async {
        permission = recorder.permission
        isDailyLimit = limit.isReached
        await store.removeUnfinishedAudio()
        pending = await store.pending(in: room.club.id)
        if !hasLoaded, let saved = await store.recaps(in: room.club.id) {
            recaps = saved
            hasLoaded = true
        }
        do {
            let fresh = await store.withLengths(try await service.recaps(in: room.club.id))
            recaps = fresh
            try await store.saveRecaps(fresh, in: room.club.id)
        } catch {
            // No internet: the saved list stays. The note strip says so.
            if !Task.isCancelled { Self.log.error("Recaps didn't load: \(error)") }
        }
        hasLoaded = true
    }

    /// Checks the microphone again, for when the reader comes back from Settings.
    func refreshPermission() {
        permission = recorder.permission
    }

    // MARK: Actions

    /// The record bar opens the agree message.
    func tapRecord() {
        guard canRecord else { return }
        startFailed = false
        message = .agree
    }

    /// "Yes, start recording". The microphone is asked for only now.
    func agree() async {
        message = nil
        if recorder.permission == .notAsked {
            _ = await recorder.askPermission()
        }
        permission = recorder.permission
        guard permission == .allowed else { return }

        let meeting = MeetingModel(room: room, service: service, store: store,
                                   recorder: recorder, player: player, limit: limit)
        do {
            try await meeting.startRecording()
            opened = .meeting(meeting)
        } catch {
            Self.log.error("Recording didn't start: \(error)")
            startFailed = true
        }
    }

    /// A recap row. A friend on an earlier chapter gets the warning first, and is never blocked.
    func open(_ recap: MeetingRecap) {
        if recap.chapter > room.myChapter {
            message = .warning(recap)
        } else {
            opened = .recap(recap)
        }
    }

    /// "Open the recap" in the warning. My chapter doesn't change.
    func openAnyway(_ recap: MeetingRecap) {
        message = nil
        opened = .recap(recap)
    }

    /// "Finish the recap" opens where the reader left.
    func finish(_ meeting: PendingMeeting) {
        opened = .meeting(MeetingModel(resuming: meeting, room: room, service: service, store: store,
                                       recorder: recorder, player: player, limit: limit))
    }
}
