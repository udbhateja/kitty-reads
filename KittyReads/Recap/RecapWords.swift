import Foundation

/// The words of the recap screens (DESIGN.md, Meeting recap). Every word on these screens
/// is English; only the summary and "who said what" use the language people spoke.
nonisolated enum RecapWords {
    // Recaps tab
    static let recordMeeting = "Record a meeting"
    static let micIsOff = "Microphone is off"
    static let empty = "No recaps yet. Record a club meeting, and your club gets a short summary and who said what."
    static let micOff = "To record, turn on the microphone."
    static let openSettings = "Open Settings"
    static let dailyLimit = "That's all for today. You can record again tomorrow."
    static let offline = "No internet. Recaps may not be up to date."
    static let finish = "Finish the recap"

    // Agree message
    static let agreeTitle = "Does everyone agree?"
    static let agreeText = "Ask everyone in the room first. The recording goes to Sarvam AI to make the recap, and Sarvam keeps a copy. It is then deleted from this phone. Your club will see the recap."
    static let agreeYes = "Yes, start recording"
    static let notNow = "Not now"

    // Recap warning
    static func warningTitle(chapter: Int) -> String { "This meeting was on Chapter \(chapter)" }
    static func warningText(myChapter: Int, chapter: Int) -> String {
        "You are on Chapter \(myChapter). The recap may give away what happens up to Chapter \(chapter)."
    }
    static let openRecap = "Open the recap"

    // Record
    static let recording = "Recording"
    static let throwAway = "Throw away the recording"
    static let keepPhone = "Keep the phone where it can hear everyone."
    static let stopsByItself = "The recording stops by itself at 10 minutes. It is deleted once the recap is ready."
    static let upTo = "Up to 10 minutes"
    static let stop = "Stop and make the recap"

    // Throw-away message
    static let throwTitle = "Throw it away?"
    static let throwText = "The recording is deleted, and your club gets no recap. You can't get it back."
    static let throwYes = "Throw it away"
    static let keepIt = "Keep it"

    // Making the recap
    static let recapTitle = "Meeting recap"
    static let making = "Making the recap. This can take a few minutes."
    static let stoppedAtLimit = "The recording stopped at 10 minutes."
    static let didntWork = "That didn't work. Your recording is still on this phone."
    static let noInternet = "No internet. Your recording will wait on this phone."
    static let nothingHeard = "Nobody could be heard in the recording, so there is no recap."
    static let tryAgain = "Try again"

    // Names
    static let namesTitle = "Name the voices"
    static let whoIsThis = "Who is this?"
    static let listenHint = "Listen to a short bit, then pick the name."
    static let someoneElse = "Someone else"
    static let you = "You"
    static let guest = "Guest"
    static let nextVoice = "Next voice"
    static let seeRecap = "See the recap"
    static let makingShort = "Making the recap…"
    static func voiceProgress(_ number: Int, of count: Int) -> String { "Voice \(number) of \(count)" }

    // Recap
    static let summary = "Summary"
    static let whoSaidWhat = "Who said what"

    /// "Sunday, 20 December".
    static func date(_ date: Date) -> String {
        let english = Locale(identifier: "en_GB")
        let weekday = date.formatted(.dateTime.weekday(.wide).locale(english))
        let day = date.formatted(.dateTime.day().month(.wide).locale(english))
        return "\(weekday), \(day)"
    }

    /// "48 minutes", "1 hour 5 minutes", "1 minute". A short recording still says "1 minute".
    static func length(_ seconds: Double) -> String {
        let minutes = max(1, Int((seconds / 60).rounded()))
        let hours = minutes / 60
        let rest = minutes % 60
        let minuteText = rest == 1 ? "1 minute" : "\(rest) minutes"
        guard hours > 0 else { return minuteText }
        let hourText = hours == 1 ? "1 hour" : "\(hours) hours"
        return rest == 0 ? hourText : "\(hourText) \(minuteText)"
    }

    /// "1 minute 30 seconds left", "45 seconds left".
    static func timeLeft(_ seconds: Double) -> String {
        let left = max(0, Int(seconds.rounded(.up)))
        let minutes = left / 60
        let rest = left % 60
        let minuteText = minutes == 1 ? "1 minute" : "\(minutes) minutes"
        let secondText = rest == 1 ? "1 second" : "\(rest) seconds"
        if minutes == 0 { return "\(secondText) left" }
        return rest == 0 ? "\(minuteText) left" : "\(minuteText) \(secondText) left"
    }

    /// "3 friends", "1 friend".
    static func friends(_ count: Int) -> String {
        count == 1 ? "1 friend" : "\(count) friends"
    }

    /// "48 minutes, 3 friends", or only "3 friends" when the length isn't known on this phone.
    static func details(_ recap: MeetingRecap) -> String {
        let friends = friends(recap.people.count)
        guard let seconds = recap.seconds else { return friends }
        return "\(length(Double(seconds))), \(friends)"
    }

    /// The big time number, minutes and seconds: "7:12".
    static func clock(_ seconds: Double) -> String {
        let whole = max(0, Int(seconds))
        return String(format: "%d:%02d", whole / 60, whole % 60)
    }

    /// VoiceOver for the time: "Recording. 7 minutes", or "Recording. 40 seconds".
    static func spokenClock(_ seconds: Double) -> String {
        let whole = max(0, Int(seconds))
        if whole < 60 { return "\(recording). \(whole == 1 ? "1 second" : "\(whole) seconds")" }
        let minutes = whole / 60
        return "\(recording). \(minutes == 1 ? "1 minute" : "\(minutes) minutes")"
    }
}
