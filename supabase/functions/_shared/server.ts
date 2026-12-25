// Shared by our Edge Functions: errors, the sign-in check, daily limits and input checks.

// Daily limits: `user` is for one person, `app` is for everyone together.
// To change them, edit here and deploy all the functions again.
// Raise the `app` numbers before we submit.
const LIMITS = {
  translate: { user: 50, app: 250 },
  ask: { user: 50, app: 250 },
  hear: { user: 50, app: 250 },
  speak: { user: 50, app: 100 }, // Lower, because reading aloud costs the most.
};

/** An error the app can read: { "error": code }. */
export class HttpError extends Error {
  readonly status: number;
  readonly code: string;

  constructor(status: number, code: string) {
    super(code);
    this.status = status;
    this.code = code;
  }
}

/** Runs one JSON endpoint. Only signed-in users (guests too) get in. */
export function serveJson(
  handler: (body: unknown, userId: string) => Promise<unknown>,
  maxBodyLength = 100_000,
) {
  Deno.serve(async (req) => {
    try {
      if (req.method !== "POST") throw new HttpError(405, "post_only");
      const userId = await signedInUser(req);
      return Response.json(await handler(await readBody(req, maxBodyLength), userId));
    } catch (error) {
      if (error instanceof HttpError) {
        return Response.json({ error: error.code }, { status: error.status });
      }
      console.error("Unexpected error:", error instanceof Error ? error.message : error);
      return Response.json({ error: "server_error" }, { status: 500 });
    }
  });
}

async function readBody(req: Request, maxLength: number): Promise<unknown> {
  const text = await req.text();
  if (text.length > maxLength) throw new HttpError(413, "too_long");
  try {
    return JSON.parse(text);
  } catch {
    throw new HttpError(400, "bad_json");
  }
}

// Supabase gives every function these keys. We never print them.
function supabaseKey(name: "SUPABASE_PUBLISHABLE_KEYS" | "SUPABASE_SECRET_KEYS"): string {
  const key = JSON.parse(Deno.env.get(name) ?? "{}").default;
  if (!key) throw new Error(`${name} has no default key`);
  return key;
}

async function signedInUser(req: Request): Promise<string> {
  const authorization = req.headers.get("Authorization");
  if (!authorization) throw new HttpError(401, "not_signed_in");
  const reply = await fetch(`${Deno.env.get("SUPABASE_URL")}/auth/v1/user`, {
    headers: { Authorization: authorization, apikey: supabaseKey("SUPABASE_PUBLISHABLE_KEYS") },
  });
  if (reply.status >= 500) throw new Error(`Sign-in check failed: ${reply.status}`);
  const user = reply.ok ? await reply.json() : null;
  if (!user?.id) throw new HttpError(401, "not_signed_in");
  return user.id;
}

/** Counts one AI use. Throws 429 with "user_limit" or "app_limit" when the day's limit is reached. */
export async function takeAIUse(userId: string, kind: keyof typeof LIMITS) {
  const reply = await fetch(`${Deno.env.get("SUPABASE_URL")}/rest/v1/rpc/take_ai_use`, {
    method: "POST",
    headers: { "Content-Type": "application/json", apikey: supabaseKey("SUPABASE_SECRET_KEYS") },
    body: JSON.stringify({
      for_user: userId,
      use_kind: kind,
      user_limit: LIMITS[kind].user,
      app_limit: LIMITS[kind].app,
    }),
  });
  if (!reply.ok) throw new Error(`Limit check failed: ${reply.status}`);
  const result = await reply.json();
  if (result !== "ok") throw new HttpError(429, result);
}

// Input checks. Each one throws 400 with the name of the bad field.

export function object(value: unknown, name: string): Record<string, unknown> {
  if (typeof value !== "object" || value === null || Array.isArray(value)) {
    throw new HttpError(400, `bad_${name}`);
  }
  return value as Record<string, unknown>;
}

export function text(value: unknown, name: string, max: number): string {
  const trimmed = typeof value === "string" ? value.trim() : "";
  if (!trimmed || trimmed.length > max) throw new HttpError(400, `bad_${name}`);
  return trimmed;
}

export function chapterNumber(value: unknown, name: string): number {
  if (!Number.isInteger(value) || (value as number) < 1) throw new HttpError(400, `bad_${name}`);
  return value as number;
}

export function list(value: unknown, name: string, max: number): unknown[] {
  if (value === undefined || value === null) return [];
  if (!Array.isArray(value) || value.length > max) throw new HttpError(400, `bad_${name}`);
  return value;
}

/** Earlier messages in this chat, oldest first. */
export type ChatTurn = { from: "reader" | "member"; text: string };

export function chatHistory(value: unknown): ChatTurn[] {
  return list(value, "history", 6).map((item) => {
    const turn = object(item, "history");
    if (turn.from !== "reader" && turn.from !== "member") throw new HttpError(400, "bad_history");
    return { from: turn.from, text: text(turn.text, "history", 2000) };
  });
}
