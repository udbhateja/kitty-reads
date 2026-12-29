# Kitty Reads: Book Club

**Website:** https://udbhateja.github.io/kitty-reads/

Start a book club with friends and read a free classic together. Ask an AI member about the book, in your own language, without spoilers.

Built for the Sarvam Year-End Hackathon 2026, Read More Books track.

**Demo video:** https://youtube.com/shorts/cGlGK0Yw4Xo

| Read | Ask in your language | No spoilers | Quiz |
| --- | --- | --- | --- |
| <img src="docs/screenshots/reader.png" width="200" alt="The reader on Chapter 2 of The Hound of the Baskervilles, with an Ask button"> | <img src="docs/screenshots/ask.png" width="200" alt="Margo answers a Hindi question and quotes the line from Chapter 1"> | <img src="docs/screenshots/spoiler.png" width="200" alt="Margo does not say who the killer is, because Chapter 3 is still closed"> | <img src="docs/screenshots/quiz.png" width="200" alt="A quiz question on Chapter 1 in Hindi, with four choices"> |

## Run the app

You need a Mac with Xcode (we use Xcode 27.2). The app runs on iPhone with iOS 26 or later.

1. Clone this repo.
2. Open `KittyReads.xcodeproj` and wait for the Swift packages to download.
3. Pick an iPhone simulator and press Run (⌘R).

The server settings are already in [`Config/App.xcconfig`](Config/App.xcconfig). They are public values. To run on your own iPhone, pick your team in Signing & Capabilities first. Sign in with Apple needs a paid Apple Developer team: with a free team, delete the `CODE_SIGN_ENTITLEMENTS` line in `Config/App.xcconfig` and use guest login.

**Buying is free.** Go to Settings (the gear on Home) and tap **Become a member**. The app uses a StoreKit test file, [`Config/KittyReads.storekit`](Config/KittyReads.storekit), so there are no real payments. Start the app with ⌘R from Xcode: if you open it again from the Home Screen, prices may not load.

## Try it in 2 minutes

1. Tap **Continue as guest**, type a name and tap **Continue**.
2. Tap **Find a book** and search for `Hound of the Baskervilles`. Tap **Download** on the first result, then **Read**.
3. Tap **Ask**, then the keyboard button. Ask `Dr. Mortimer ki stick par kya likha tha?` Margo answers in Hindi and shows the line from Chapter 1.
4. Now ask `Who is the killer?` Margo won't say: later chapters are still closed.
5. Go back to the book. Tap **Chapter 1 of 15**, tap chapter **2**, then **Go to Chapter 2**. Open the chapter list again and tap **Quiz me on Chapter 1**.

## What works today

- **Sign in with Apple:** one tap, and your clubs and club chat come back on a new phone. Or **continue as a guest**: type a name, no email or password.
- **Delete my account:** in Settings. It deletes your account on our server and signs out. Your club messages stay, as "Neha (Deleted)".
- **Books:** search Project Gutenberg, download a free classic and read it on your phone.
- **Your own books:** import an EPUB or PDF from Files.
- **PDFs:** Ask works when the pages have real text. Chapters come from the PDF's outline, or in blocks of 15 pages. On a scanned page, tap **Read page** to get its words and hear them.
- **Real chapters:** the app finds the chapters in an EPUB, even when one file holds many. When it isn't sure, Sarvam picks them from the contents list.
- **Locked chapter names:** chapters you haven't reached show a lock, not their names.
- **AI members:** Margo, Quill and Paige answer from the chapters you have reached. Ask from the reader, or select a line.
- **Translate:** select a line and tap Translate to read it in your language.
- **Your language:** English, Hindi, Bengali, Tamil, Telugu, Kannada, Malayalam, Marathi, Gujarati, Punjabi or Odia. Answers show in English letters.
- **Voice:** ask by talking, and tap Listen to hear an answer.
- **Quiz:** up to 5 questions on the chapters you have finished. Open it from the chapter list.
- **Clubs:** start one, or join with a code. Live chat, and see which chapter each friend is on. A message from a later chapter stays hidden until you get there, unless its sender shares it with everyone. Clubs read free books only.
- **Ask AI in the club:** an AI member answers in the club chat. Friends who are behind you don't see the answer until they catch up.
- **Meeting recap:** record a meeting in the room on one phone, name each voice, and get a short summary and who said what.

The app's own buttons and menus are in English.

## No spoilers

1. The app sends the server only passages from chapters you have reached. This is done in code.
2. Sarvam Prism then checks each answer before you see it, and holds back one that likely gives away a later part. If Prism fails or is too slow, the answer is shown.

## Membership

| What you get | Free | Member |
| --- | --- | --- |
| Books on your shelf | 3, plus your club's book | No limit |
| Questions a day | 10 | 100 |
| Talk and listen a day | 3 | 30 |
| Clubs | 1 | No limit |
| Meeting recaps | None | 1 a day |

A Member pays ₹599 a year, or ₹1,799 once ($9.99 and $29.99 in the US).

In this hackathon build only the books row is enforced. For everything else, everyone gets the [server limits](#limits) below.

## Sarvam AI

The app never calls Sarvam directly. Our Supabase Edge Functions in [`supabase/functions`](supabase/functions) do, so the key stays on the server.

| Edge Function | What it does | Sarvam model |
| --- | --- | --- |
| [`translate-question`](supabase/functions/translate-question/index.ts) | Finds the question's language and prepares the book search | Sarvam 105B (`sarvam-105b-conversations`) |
| [`ask`](supabase/functions/ask/index.ts) | Answers from the book, also in club chat, then checks for spoilers | Sarvam 105B and Prism (`sarvam-prism`) |
| [`translate-line`](supabase/functions/translate-line/index.ts) | Puts a picked line into your language | Sarvam Translate (`mayura:v1`) |
| [`hear-question`](supabase/functions/hear-question/index.ts) | Turns a spoken question into clean text | Sarvam Dictate (`dictate-v1-2026-11-05`) |
| [`speak-answer`](supabase/functions/speak-answer/index.ts) | Reads an answer aloud | Bulbul (`bulbul:v3`) |
| [`make-quiz`](supabase/functions/make-quiz/index.ts) | Makes and checks the quiz | Sarvam 105B |
| [`hear-meeting`](supabase/functions/hear-meeting/index.ts) | Turns a meeting recording into text, with the speakers kept apart | Saaras (`saaras:v4`) |
| [`make-recap`](supabase/functions/make-recap/index.ts) | Writes the summary and who said what | Sarvam 105B |
| [`read-page`](supabase/functions/read-page/index.ts) | Reads one scanned PDF page | Sarvam Document AI |
| [`find-chapters`](supabase/functions/find-chapters/index.ts) | Picks a book's real chapters from its contents, when the app's own rules aren't sure | Sarvam 105B |
| [`delete-account`](supabase/functions/delete-account/index.ts) | Deletes your account | None |

## Run the tests

In Xcode, press ⌘U. Or in the repo folder, with the name of a simulator you have (`xcrun simctl list devices available` shows them):

```bash
xcodebuild test -project KittyReads.xcodeproj -scheme KittyReads -destination 'platform=iOS Simulator,name=iPhone 17' -parallel-testing-enabled NO
```

One StoreKit test (`pricesAndPurchases`) fails on some simulators, such as our iPhone SE with iOS 26.4.

## Run your own server

You need a [Supabase](https://supabase.com) project, the [Supabase CLI](https://supabase.com/docs/guides/local-development/cli/getting-started) and a [Sarvam](https://www.sarvam.ai) API key.

1. Create a Supabase project.
2. In its Authentication settings, turn on anonymous sign-ins. For Sign in with Apple, also turn on **Allow manual linking** and the **Apple** provider, with the client ID `app.kittyreads.bookclub`.
3. In the repo folder, run:

```bash
supabase init
supabase login
supabase link --project-ref YOUR_PROJECT_REF
supabase db push
supabase secrets set SARVAM_API_KEY=YOUR_SARVAM_KEY
supabase functions deploy
```

   For "Delete my account" with Sign in with Apple, also set `APPLE_TEAM_ID`, `APPLE_KEY_ID` and `APPLE_PRIVATE_KEY` (a key with Sign in with Apple turned on, from your Apple Developer account), so the server can revoke the Apple token. Guests don't need them.

4. In `Config/App.xcconfig`, set `SUPABASE_URL` and `SUPABASE_PUBLISHABLE_KEY` to your project's values. Keep `$()` between the two slashes of the URL. Never put a secret key here.

## Limits

Sarvam credits are shared, so the server has daily limits. They reset at midnight India time.

| Per day | One person | Whole app |
| --- | --- | --- |
| AI questions (making a quiz counts as one) | 50 | 250 |
| Questions asked by voice | 50 | 250 |
| Answers read aloud | 50 | 100 |
| Lines translated (up to 300 characters each) | 30 | 150 |
| Meeting recaps (up to 10 minutes each) | 1 | 5 |
| Scanned pages read | 20 | 100 |
| New chapter lists from the AI | 5 | 50 |

Finding a question's language is counted on its own, with the same limit as AI questions. A free book's chapter list is saved, so the AI makes it only once for everyone.

To change them, edit `LIMITS` in [`supabase/functions/_shared/server.ts`](supabase/functions/_shared/server.ts) and deploy the functions again.

## Known limits

- The meeting recap is in person only: one phone records the room.
- PDFs have no quiz, and no Ask or Translate on a selected line.
- Scanned PDFs have no AI member, only **Read page**.
- A few books still get the wrong chapter list.
- Close languages can mix: a short Bengali question is sometimes answered in Hindi.
- In Indian-language quizzes, a choice can stay in English.
