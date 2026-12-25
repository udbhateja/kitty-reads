// Calls Sarvam. `callSarvam` sends one request, and `askSarvam` gets checked JSON from Sarvam 105B.
import { HttpError } from "./server.ts";

/**
 * Sends one request to Sarvam and turns its errors into ours. With no body it is a GET.
 * A request that takes longer than `timeoutMs` gives 503 "ai_not_reached".
 */
// deno-lint-ignore no-explicit-any
export async function callSarvam(name: string, path: string, body?: FormData | object, timeoutMs = 25_000): Promise<any> {
  const key = Deno.env.get("SARVAM_API_KEY");
  if (!key) throw new Error("SARVAM_API_KEY is missing");

  const isForm = body instanceof FormData;
  let reply: Response;
  try {
    reply = await fetch(`https://api.sarvam.ai${path}`, {
      method: body === undefined ? "GET" : "POST",
      headers: { "api-subscription-key": key, ...(isForm || body === undefined ? {} : { "Content-Type": "application/json" }) },
      body: body === undefined ? undefined : isForm ? body : JSON.stringify(body),
      signal: AbortSignal.timeout(timeoutMs),
    });
  } catch {
    throw new HttpError(503, "ai_not_reached");
  }
  if (reply.ok) return await reply.json();

  // Only the status goes in the log. The body could repeat what the reader said.
  console.error(`${name}: Sarvam said ${reply.status}`);
  if (reply.status === 429 || reply.status >= 500) throw new HttpError(503, "ai_busy");
  if (reply.status === 402) throw new HttpError(503, "ai_no_credits");
  if (reply.status === 400 || reply.status === 422) throw new HttpError(502, "ai_refused");
  throw new HttpError(502, "ai_failed");
}

export type Message = { role: "system" | "user"; content: string };

/** Throw this from `check` when the reply is not usable. */
export class BadReply extends Error {}

/**
 * Asks for JSON that follows `schema`, then runs `check` on it.
 * A bad reply is tried once more, and the AI is told what was wrong.
 * After that it throws 502 "bad_reply".
 */
export async function askSarvam<Reply>(
  options: {
    name: string;
    schema: Record<string, unknown>;
    messages: Message[];
    maxTokens: number;
    /** `lastTry` lets a check accept a reply that is good enough. */
    check: (json: Record<string, unknown>, lastTry: boolean) => Reply;
  },
): Promise<Reply> {
  let messages = options.messages;
  for (let attempt = 1; attempt <= 2; attempt++) {
    try {
      return options.check(await callOnce({ ...options, messages }), attempt === 2);
    } catch (error) {
      if (!(error instanceof BadReply)) throw error;
      console.warn(`${options.name}: bad reply, try ${attempt}: ${error.message}`);
      const fix = `Your last reply was not usable: ${error.message}. Reply again and fix that.`;
      messages = [...options.messages.slice(0, -1), {
        role: "user",
        content: `${options.messages.at(-1)?.content}\n\n(${fix})`,
      }];
    }
  }
  throw new HttpError(502, "bad_reply");
}

async function callOnce(
  { name, schema, messages, maxTokens }: {
    name: string;
    schema: Record<string, unknown>;
    messages: Message[];
    maxTokens: number;
  },
): Promise<Record<string, unknown>> {
  const result = await callSarvam(name, "/v2/chat/completions", {
    // The chat version of Sarvam 105B. It never spends tokens on thinking.
    model: "sarvam-105b-conversations",
    messages,
    temperature: 0.2,
    max_tokens: maxTokens,
    response_format: { type: "json_schema", json_schema: { name, strict: true, schema } },
  });
  const choice = result.choices?.[0];
  console.log(JSON.stringify({ name, finish: choice?.finish_reason, usage: result.usage }));
  try {
    const json = JSON.parse(choice?.message?.content ?? "");
    if (typeof json === "object" && json !== null && !Array.isArray(json)) return json;
  } catch {
    // Falls through to the error below.
  }
  throw new BadReply("not a JSON object");
}

/** True when the text ends like a sentence. A stray " in a reply can cut the text off. */
export function isWhole(text: string): boolean {
  return /[.!?।…]['"’”)\]]*$/.test(text.trim());
}

/** A string field that must not be empty. */
export function field(json: Record<string, unknown>, name: string): string {
  const value = json[name];
  if (typeof value !== "string" || !value.trim()) throw new BadReply(`${name} is empty`);
  return value.trim();
}
