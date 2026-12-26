// POST /functions/v1/read-page
// Reads the words on one scanned PDF page with Sarvam Document AI (ticket 2.3.2).
// The PDF stays on the phone: the app sends one picture of the page the reader is on,
// and only when they tap "Read page".
//
// Start: { image, language } - a JPEG of the page in base64 (up to MAX_IMAGE_BYTES), and the
//        language it is written in (one of LANGUAGES). This counts one of the day's read pages.
// Wait:  { job } - the `job` from the last reply, to keep waiting for the same page.
// Out:   { text }  - the page's words in its own letters, as plain text. "" when it has none.
//      | { job }   - not read yet: send it back. Document AI is a job, and the app's network
//                    wait is 60 seconds, so no request here waits longer than WAIT_MS.
//
// Nothing is stored on our side. Sarvam keeps its own copy of the job (8 days, its docs say).

import { isLanguage } from "../_shared/languages.ts";
import { callSarvam } from "../_shared/sarvam.ts";
import { HttpError, object, serveJson, takeAIUse } from "../_shared/server.ts";
import { plainText } from "./markdown.ts";
import { readMarkdown } from "./zip.ts";

/** A JPEG of one page from the app is 200 to 600 KB. The app's own limit is the same number. */
export const MAX_IMAGE_BYTES = 1_500_000;
/** The longest text sent back. A dense page is about 4,000 characters. */
const MAX_TEXT = 10_000;
/** How long one request waits for the job, and how often it asks. Sarvam's sample asks every 5 s. */
const WAIT_MS = 40_000;
const CHECK_EVERY_MS = 5_000;
/** A job that takes longer than this is taken as failed. */
const GIVE_UP_AFTER_MS = 5 * 60 * 1000;
const DOC_AI = "/doc-ai/v1/job";

serveJson(async (input, userId) => {
  const body = object(input, "body");
  if (body.job !== undefined) {
    const { jobId, startedAt } = await openJob(body.job, userId);
    return await waitFor(jobId, startedAt, userId);
  }

  const language = body.language;
  if (!isLanguage(language)) throw new HttpError(400, "bad_language");
  const image = pageImage(body.image);

  await takeAIUse(userId, "read_page");

  const form = new FormData();
  form.append("file", image);
  form.append("language", language);
  form.append("output_format", "md"); // "markdown" is refused
  const job = await callSarvam("read_page", `${DOC_AI}/parse`, form, 30_000);
  const jobId = job.job_id;
  if (typeof jobId !== "string" || !/^[\w-]{1,100}$/.test(jobId)) throw new HttpError(502, "ai_failed");
  console.log(JSON.stringify({ name: "read_page", bytes: image.size, language }));
  return await waitFor(jobId, Date.now(), userId);
}, Math.ceil(MAX_IMAGE_BYTES * 4 / 3) + 200);

/** Asks how the job is going until it ends or WAIT_MS has passed. */
async function waitFor(jobId: string, startedAt: number, userId: string) {
  const until = Date.now() + WAIT_MS;
  while (true) {
    const status = await callSarvam("read_page", `${DOC_AI}/${jobId}/status`);
    switch (status.status) {
      case "completed":
      case "partially_completed":
        return { text: await download(jobId) };
      case "failed":
      case "rejected":
        console.error(`read_page: job ${status.status}`);
        throw new HttpError(502, "ai_failed");
    }
    if (Date.now() - startedAt > GIVE_UP_AFTER_MS) throw new HttpError(502, "ai_failed");
    if (Date.now() + CHECK_EVERY_MS > until) return { job: await signJob(jobId, startedAt, userId) };
    await new Promise((resolve) => setTimeout(resolve, CHECK_EVERY_MS));
  }
}

/** Gets the job's ZIP and turns its Markdown into plain text. */
async function download(jobId: string): Promise<string> {
  const link = await callSarvam("read_page", `${DOC_AI}/${jobId}/download-url`);
  if (typeof link.url !== "string" || !link.url.startsWith("https://")) throw new HttpError(502, "ai_failed");
  let zip: Response;
  try {
    zip = await fetch(link.url, {
      headers: typeof link.headers === "object" && link.headers !== null ? link.headers : {},
      signal: AbortSignal.timeout(15_000),
    });
  } catch {
    throw new HttpError(503, "ai_not_reached");
  }
  if (!zip.ok) {
    console.error(`read_page: download said ${zip.status}`);
    throw new HttpError(502, "ai_failed");
  }
  const markdown = await readMarkdown(new Uint8Array(await zip.arrayBuffer()));
  if (markdown === null) throw new HttpError(502, "bad_reply");
  return plainText(markdown).slice(0, MAX_TEXT);
}

/** Checks the picture before it costs anything. */
function pageImage(value: unknown): File {
  let bytes: Uint8Array<ArrayBuffer>;
  try {
    bytes = Uint8Array.from(atob(value as string), (letter) => letter.charCodeAt(0));
  } catch {
    throw new HttpError(400, "bad_image");
  }
  if (bytes.length > MAX_IMAGE_BYTES) throw new HttpError(413, "too_long");
  // Every JPEG starts with FF D8 FF.
  if (bytes.length < 100 || bytes[0] !== 0xFF || bytes[1] !== 0xD8 || bytes[2] !== 0xFF) {
    throw new HttpError(400, "bad_image");
  }
  return new File([bytes], "page.jpg", { type: "image/jpeg" });
}

// The `job` the app sends back is "<Sarvam's job id>.<start time>.<signature>". The signature
// is made with a server secret, over the user too, so nobody can wait on someone else's page.

async function signJob(jobId: string, startedAt: number, userId: string): Promise<string> {
  return `${jobId}.${startedAt}.${await signature(`${userId}|${jobId}|${startedAt}`)}`;
}

async function openJob(value: unknown, userId: string): Promise<{ jobId: string; startedAt: number }> {
  const parts = typeof value === "string" && value.length <= 300 ? value.split(".") : [];
  const [jobId, started, signed] = parts;
  const startedAt = Number(started);
  if (parts.length !== 3 || !/^[\w-]{1,100}$/.test(jobId) || !Number.isSafeInteger(startedAt)) {
    throw new HttpError(400, "bad_job");
  }
  if (signed !== await signature(`${userId}|${jobId}|${startedAt}`)) throw new HttpError(400, "bad_job");
  return { jobId, startedAt };
}

async function signature(text: string): Promise<string> {
  const secret = Deno.env.get("SARVAM_API_KEY");
  if (!secret) throw new Error("SARVAM_API_KEY is missing");
  const key = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(`read-page|${secret}`),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const signed = new Uint8Array(await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(text)));
  return Array.from(signed, (byte) => byte.toString(16).padStart(2, "0")).join("");
}
