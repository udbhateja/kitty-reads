# Kitty Reads: Book Club

Start a book club with friends and read a free classic together. Ask an AI member about the book, in your own language, without spoilers.

Built for the Sarvam Year-End Hackathon 2026, Read More Books track.

**Demo video:** https://youtube.com/shorts/cGlGK0Yw4Xo

## What works today

- **Guest login:** type a name. No email or password.
- **Books:** search Project Gutenberg, download a free classic and read it on your phone.
- **AI members:** Margo, Quill and Paige answer from the chapters you have reached. Ask from the reader, or select a line.
- **Your language:** English, Hindi, Bengali, Tamil, Telugu, Kannada, Malayalam, Marathi, Gujarati, Punjabi or Odia. Answers show in English letters.
- **Voice:** ask by talking, and tap Listen to hear an answer.
- **Quiz:** 5 questions on the chapters you have finished. Open it from the chapter list.
- **Clubs:** start one, or join with a code. Live chat, and see which chapter each friend is on. A message from a later chapter stays hidden until you get there, unless its sender shares it with everyone.

The app's own buttons and menus are in English.

## Coming next

- Meeting recap that shows who said what
- "Ask AI" inside the club chat
- Adding your own EPUB or PDF

## Sarvam AI

The app never calls Sarvam directly. Our Supabase Edge Functions in [`supabase/functions`](supabase/functions) do, so the key stays on the server.

| Sarvam model | Used for | Edge Function |
| --- | --- | --- |
| Sarvam 105B (`sarvam-105b-conversations`) | Find the question's language and prepare the book search | `translate-question` |
| Sarvam 105B | Answer from the book | `ask` |
| Sarvam 105B | Make the quiz | `make-quiz` |
| Sarvam Translate (`mayura:v1`) | Put a picked line into your language | `translate-line` |
| Saaras (`saaras:v4`) | Speech to text | `hear-question` |
| Bulbul (`bulbul:v3`) | Text to speech | `speak-answer` |

## Run the app

You need a Mac with Xcode (we use Xcode 27.2). The app runs on iPhone with iOS 26 or later.

1. Clone this repo.
2. Open `KittyReads.xcodeproj` and wait for the Swift packages to download.
3. Pick an iPhone simulator and press Run.

The server settings are already in [`Config/App.xcconfig`](Config/App.xcconfig). They are public values.

## Run your own server

You need a [Supabase](https://supabase.com) project, the [Supabase CLI](https://supabase.com/docs/guides/local-development/cli/getting-started) and a [Sarvam](https://www.sarvam.ai) API key.

1. Create a Supabase project.
2. In its Authentication settings, turn on anonymous sign-ins.
3. In the repo folder, run:

```bash
supabase init
supabase login
supabase link --project-ref YOUR_PROJECT_REF
supabase db push
supabase secrets set SARVAM_API_KEY=YOUR_SARVAM_KEY
supabase functions deploy
```

4. In `Config/App.xcconfig`, set `SUPABASE_URL` and `SUPABASE_PUBLISHABLE_KEY` to your project's values. Keep `$()` between the two slashes of the URL. Never put a secret key here.

## Limits

Sarvam credits are shared, so the server has daily limits. They reset at midnight India time.

| Per day | One person | Whole app |
| --- | --- | --- |
| AI questions (making a quiz counts as one) | 50 | 250 |
| Questions asked by voice | 50 | 250 |
| Answers read aloud | 50 | 100 |
| Lines translated (up to 300 characters each) | 30 | 150 |

To change them, edit `LIMITS` in [`supabase/functions/_shared/server.ts`](supabase/functions/_shared/server.ts) and deploy the functions again.
