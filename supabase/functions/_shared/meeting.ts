/** One turn in a meeting, as hear-meeting gives it. `speaker` is Sarvam's label for a voice ("0", "1", ...). */
export type MeetingLine = { speaker: string; text: string; start: number; end: number };
