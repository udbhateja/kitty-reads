// POST /functions/v1/hear-meeting
// Turns a club meeting's recording into a transcript with the speakers kept apart.
// Sarvam needs a minute or more for this, so the app sends the recording once and then asks how it is going.
//
// Start:  the M4A file itself as the body (Content-Type: audio/mp4), not base64. 5 seconds to 10 minutes.
//         Optional ?speakers=N (2 to 10) when the app knows how many people talked.
//         Out: { meetingId, seconds }. This counts the person's 1 recap of the day.
// Check:  { meetingId } as JSON, every 10 seconds or so.
//         Out: { state: "hearing" }
//            | { state: "heard", language, speakers: ["0", "1"], lines: [{ speaker, text, start, end }] }
//            | { state: "done", recap }   (make-recap already ran: the same recap it gave)
//            | { state: "failed" }        (the recap use is given back; record again)
//
// Text is in English letters. `speaker` is Sarvam's label for a voice ("0", "1", ...): the app asks who it is.
// start and end are seconds into the recording, so the app can play a voice back.
// The audio is never stored on our side. Sarvam keeps its own copy of the job.

import { isEnglishLetters, isLanguage } from "../_shared/languages.ts";
import { callSarvam } from "../_shared/sarvam.ts";
import type { MeetingLine } from "../_shared/meeting.ts";
import { HttpError, object, readJson, serverRpc, serveRequest, takeAIUse } from "../_shared/server.ts";
import { m4aSeconds } from "./m4a.ts";

/** The longest recording (Uday's choice). Sarvam charges ₹0.59 a minute. */
export const MAX_SECONDS = 10 * 60;
const MIN_SECONDS = 5;
/** 10 minutes at the app's 32 kbps is 2.4 MB; this leaves room for a higher bit rate. */
const MAX_BYTES = 6_000_000;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
/** A job that takes longer than this is taken as failed. */
const GIVE_UP_AFTER_MS = 20 * 60 * 1000;

serveRequest(async (req, userId) => {
  const type = req.headers.get("Content-Type") ?? "";
  if (type.startsWith("application/json")) {
    const meetingId = object(await readJson(req, 1000), "body").meetingId;
    if (typeof meetingId !== "string" || !UUID.test(meetingId)) throw new HttpError(400, "bad_meetingId");
    return await check(userId, meetingId);
  }
  return await start(req, userId);
});

async function start(req: Request, userId: string) {
  const audio = await readAudio(req); // first, so every answer comes back at once (see readAudio)
  const speakers = speakerCount(new URL(req.url).searchParams.get("speakers"));
  const seconds = m4aSeconds(audio);
  if (seconds === null) throw new HttpError(400, "bad_audio");
  if (seconds < MIN_SECONDS) throw new HttpError(400, "too_short");
  if (seconds > MAX_SECONDS) throw new HttpError(413, "too_long");

  await takeAIUse(userId, "recap");
  const meetingId = await serverRpc("start_meeting", { for_user: userId, audio_seconds: Math.ceil(seconds) }) as string;
  try {
    const jobId = await sendToSarvam(audio, speakers);
    await serverRpc("set_meeting_job", { meeting_id: meetingId, sarvam_job: jobId });
  } catch (error) {
    await serverRpc("fail_meeting", { meeting_id: meetingId });
    throw error;
  }
  console.log(JSON.stringify({ name: "hear_meeting", seconds: Math.round(seconds), speakers }));
  return { meetingId, seconds: Math.round(seconds) };
}

/** Creates Sarvam's batch job, uploads the recording and starts the job. Returns the job's id. */
async function sendToSarvam(audio: Uint8Array<ArrayBuffer>, speakers: number | null): Promise<string> {
  const job = await callSarvam("hear_meeting", "/speech-to-text/job/v1", {
    job_parameters: {
      model: "saaras:v4",
      mode: "translit", // English letters
      language_code: "unknown", // finds the language by itself
      with_diarization: true, // keeps the speakers apart
      ...(speakers ? { num_speakers: speakers } : {}),
    },
  });
  const jobId = job.job_id;
  if (typeof jobId !== "string" || !jobId) throw new HttpError(502, "ai_failed");

  const upload = await callSarvam("hear_meeting", "/speech-to-text/job/v1/upload-files", {
    job_id: jobId,
    files: ["meeting.m4a"],
  });
  const uploadUrl = upload.upload_urls?.["meeting.m4a"]?.file_url;
  if (typeof uploadUrl !== "string" || !uploadUrl.startsWith("https://")) throw new HttpError(502, "ai_failed");
  // A storage link that holds its own permission. It never gets our Sarvam key.
  const put = await fetch(uploadUrl, {
    method: "PUT",
    headers: { "x-ms-blob-type": "BlockBlob", "Content-Type": "audio/mp4" },
    body: audio,
    signal: AbortSignal.timeout(60_000),
  }).catch(() => null);
  if (!put?.ok) {
    console.error(`hear_meeting: upload said ${put?.status ?? "nothing"}`);
    throw new HttpError(503, "ai_not_reached");
  }

  await callSarvam("hear_meeting", `/speech-to-text/job/v1/${jobId}/start`, {});
  return jobId;
}

type Meeting = {
  state: "hearing" | "heard" | "done" | "failed";
  jobId: string | null;
  lines: MeetingLine[] | null;
  language: string | null;
  recap: unknown;
  createdAt: string;
  checkNow: boolean;
};

async function check(userId: string, meetingId: string) {
  const meeting = await serverRpc("check_meeting", { for_user: userId, meeting_id: meetingId }) as Meeting | null;
  if (!meeting) throw new HttpError(404, "no_meeting");

  if (meeting.state === "hearing") {
    if (Date.now() - Date.parse(meeting.createdAt) > GIVE_UP_AFTER_MS) {
      await serverRpc("fail_meeting", { meeting_id: meetingId });
      return { state: "failed" };
    }
    if (!meeting.checkNow || !meeting.jobId) return { state: "hearing" };
    const heard = await askSarvam(meeting.jobId);
    if (heard === "hearing") return { state: "hearing" };
    if (heard === "failed") {
      await serverRpc("fail_meeting", { meeting_id: meetingId });
      return { state: "failed" };
    }
    await serverRpc("meeting_heard", { meeting_id: meetingId, heard_lines: heard.lines, heard_language: heard.language });
    return heardReply(heard.lines, heard.language);
  }
  if (meeting.state === "heard") return heardReply(meeting.lines ?? [], meeting.language);
  if (meeting.state === "done") return { state: "done", recap: meeting.recap };
  return { state: "failed" };
}

function heardReply(lines: MeetingLine[], language: string | null) {
  return { state: "heard", language, speakers: [...new Set(lines.map((line) => line.speaker))], lines };
}

/** Asks Sarvam how the job is going. When it is done, gets the transcript. */
async function askSarvam(jobId: string): Promise<"hearing" | "failed" | { lines: MeetingLine[]; language: string | null }> {
  // deno-lint-ignore no-explicit-any
  let status: any;
  try {
    status = await callSarvam("hear_meeting", `/speech-to-text/job/v1/${jobId}/status`);
  } catch (error) {
    // Busy or not reached: the app asks again in a moment.
    if (error instanceof HttpError && error.status === 503) return "hearing";
    throw error;
  }
  const state = status.job_state;
  if (state === "Failed") {
    console.error(`hear_meeting: job failed: ${status.error_message ?? ""}`.slice(0, 300));
    return "failed";
  }
  if (state !== "Completed") return "hearing";

  const task = status.job_details?.[0];
  const output = task?.outputs?.[0]?.file_name;
  if (task?.state !== "Success" || typeof output !== "string") {
    console.error(`hear_meeting: no transcript: ${task?.state} ${task?.error_message ?? ""}`.slice(0, 300));
    return "failed";
  }
  const download = await callSarvam("hear_meeting", "/speech-to-text/job/v1/download-files", {
    job_id: jobId,
    files: [output],
  });
  const fileUrl = download.download_urls?.[output]?.file_url;
  if (typeof fileUrl !== "string" || !fileUrl.startsWith("https://")) return "failed";
  const file = await fetch(fileUrl, { signal: AbortSignal.timeout(25_000) }).catch(() => null);
  if (!file?.ok) return "hearing"; // try again on the next check
  return transcript(await file.json());
}

/** Sarvam's diarized transcript as our lines. Lines in a row from the same voice are joined. */
// deno-lint-ignore no-explicit-any
export function transcript(json: any): { lines: MeetingLine[]; language: string | null } {
  const entries = Array.isArray(json?.diarized_transcript?.entries) ? json.diarized_transcript.entries : [];
  const lines: MeetingLine[] = [];
  for (const entry of entries) {
    const text = typeof entry?.transcript === "string" ? entry.transcript.trim() : "";
    if (!text) continue;
    const speaker = String(entry.speaker_id ?? "0");
    const start = Number(entry.start_time_seconds) || 0;
    const end = Number(entry.end_time_seconds) || start;
    const last = lines.at(-1);
    if (last?.speaker === speaker) {
      last.text = `${last.text} ${text}`;
      last.end = end;
    } else {
      lines.push({ speaker, text, start: round(start), end: round(end) });
    }
  }
  for (const line of lines) line.end = round(line.end);
  // translit mode gives English letters. A stray word in another script is dropped, never shown.
  for (const line of lines) {
    if (!isEnglishLetters(line.text)) line.text = line.text.split(/\s+/).filter(isEnglishLetters).join(" ");
  }
  const language = isLanguage(json?.language_code) ? json.language_code : null;
  return { lines: lines.filter((line) => line.text), language };
}

function round(seconds: number): number {
  return Math.round(seconds * 10) / 10;
}

function speakerCount(value: string | null): number | null {
  if (value === null) return null;
  const count = Number(value);
  if (!Number.isInteger(count) || count < 2 || count > 10) throw new HttpError(400, "bad_speakers");
  return count;
}

/**
 * Reads the body, but keeps no more than MAX_BYTES. A bigger body is still read to the end and thrown away:
 * Supabase only sends our answer once the whole body has been read, so stopping early leaves the app waiting.
 */
async function readAudio(req: Request): Promise<Uint8Array<ArrayBuffer>> {
  if (!req.body) throw new HttpError(400, "bad_audio");
  const parts: Uint8Array[] = [];
  let size = 0;
  for await (const part of req.body) {
    size += part.length;
    if (size > MAX_BYTES * 5) break; // far too big: give up reading
    if (size <= MAX_BYTES) parts.push(part);
  }
  if (size > MAX_BYTES) throw new HttpError(413, "too_long");
  const audio = new Uint8Array(size);
  let offset = 0;
  for (const part of parts) {
    audio.set(part, offset);
    offset += part.length;
  }
  return audio;
}
