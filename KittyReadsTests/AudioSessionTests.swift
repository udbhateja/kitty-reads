import Testing
@testable import KittyReads

/// Ticket 5.5: who may use the audio session, and when it goes off.
/// Only the rules in `AudioUsers`: no real audio session.
struct AudioSessionTests {
    @Test func aVoiceSetsPlaybackWhenNothingRecords() {
        let users = AudioUsers()
        #expect(users.setsCategory(for: .playing))
        #expect(users.setsCategory(for: .recording))
    }

    @Test func aVoiceJoinsTheMicrophoneInsteadOfStoppingIt() {
        var users = AudioUsers()
        users.began(.recording)
        // Switching to playback would stop the recording, so the voice plays under play-and-record.
        #expect(!users.setsCategory(for: .playing))
        users.began(.playing)
        #expect(users.playing == 1)
        #expect(users.recording == 1)
    }

    @Test func theMicrophoneSetsItsOwnCategoryWhileAVoicePlays() {
        var users = AudioUsers()
        users.began(.playing)
        #expect(users.setsCategory(for: .recording))
    }

    @Test func aVoiceSetsPlaybackAgainOnceTheMicrophoneIsDone() {
        var users = AudioUsers()
        users.began(.recording)
        users.ended(.recording)
        #expect(users.setsCategory(for: .playing))
    }

    @Test func theSessionStaysOnUntilTheLastUserEnds() {
        var users = AudioUsers()
        users.began(.recording)
        users.began(.playing)
        users.ended(.recording)
        #expect(!users.isEmpty)
        users.ended(.playing)
        #expect(users.isEmpty)
    }

    @Test func twoVoicesKeepItOnUntilBothEnd() {
        var users = AudioUsers()
        users.began(.playing)
        users.began(.playing)
        users.ended(.playing)
        #expect(!users.isEmpty)
        users.ended(.playing)
        #expect(users.isEmpty)
    }

    @Test func anEndWithNoBeginChangesNothing() {
        var users = AudioUsers()
        users.began(.playing)
        // The microphone never began, so its end mustn't turn the session off under the voice.
        let micEnded = users.ended(.recording)
        #expect(!micEnded)
        #expect(users.playing == 1)
        #expect(!users.isEmpty)
        let voiceEnded = users.ended(.playing)
        #expect(voiceEnded)
        #expect(users.isEmpty)
        let endedAgain = users.ended(.playing)
        #expect(!endedAgain)
        #expect(users.isEmpty)
    }
}
