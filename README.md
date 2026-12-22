# Secret Santa (team gift exchange)

A small web app for running a Secret Santa inside a team. Players join under a **codename** (never their real name), keep a **wishlist** of up to 10 items with optional Shopee links, and after the organizer runs the **draw** each player sees only the person they are gifting. Real names are collected at sign-up but kept **sealed**: nobody can read them, including the organizer, until the event day.

It is one static page plus a Postgres database. No build step, no framework, no server code of your own.

## What the app does

| For players | For the organizer |
|---|---|
| Pick a codename, a pixel buddy (19 to choose from) and a colour | Unlock with a secret organizer key |
| Enter a real name (stored sealed) and promise the codename is not it | Edit title, welcome text, budget and dates |
| Wishlist: up to 10 items, add, edit, remove, optional Shopee link | Remove a player (before the draw) |
| After the draw: press Reveal to see your match and their wishlist | Draw names (needs 3+ players) and redo the draw |
| After the draw: chat privately with your giftee (shown by codename after you reveal them) and with your Secret Santa (never named: a giftee must not learn who their Santa is; 500 characters per message, 20 per minute) | Cannot read chats. Redoing the draw deletes them |
| Optional Google sign-in so an entry can be opened from any device | Switch "Google sign-in required" on or off |
| | Open the sealed real names on or after the event day, behind a warning. Players are told it was opened |

## How it is built

```
browser (index.html, vanilla JS)
   |  HTTPS: POST /rest/v1/rpc/<function>   (the only thing the page ever calls)
   v
Supabase PostgREST  -->  17 SECURITY DEFINER SQL functions  -->  4 locked tables
                                  (all rules live here)           (RLS on, no policies, no grants)
Optional: Supabase Auth with the Google provider (only used to identify a player across devices)
```

Key design choices worth knowing before you read the code:

- **The browser never touches the tables.** They have row level security enabled, no policies, and all privileges revoked from `anon` and `authenticated`. Every read and write goes through a function that checks the rules itself.
- **Identity.** Anonymous mode: a random UUID token stored in the browser's localStorage identifies the player. Google mode (`require_google = true`): the token is ignored and the Supabase auth user identifies the player, which makes entries work on any device.
- **Organizer.** There is no organizer account. A random key stored in `game_config.organizer_key` is passed to every `admin_*` function. The organizer pastes it into the page once (kept in their localStorage).
- **The draw.** `admin_draw` shuffles the players with `gen_random_uuid()` ordering (a cryptographically secure source), then each player gifts to the next one in the shuffled circle. This guarantees nobody draws themselves and, with 3+ players, nobody can be paired in a swap. It does not sample uniformly from all possible derangements, only from circular arrangements.
- **Sealed names.** `get_state` never returns `real_name` of anyone but the caller. `admin_reveal` returns everyone's real name and match, but only on or after `reveal_on`. `reveal_on` is copied from `gift_by` at the first draw and never changes afterwards; the dates are also locked after the draw, so redo plus a new date cannot move it.
- **Links.** Wishlist links must be `https` addresses on a fixed list of Shopee domains. Checked in the database (`shopee_url_ok`) and again in the page.
- **No animations anywhere**, by request.

## Files

```
index.html                 the whole app (HTML + CSS + JS in one file)
privacy.html              privacy policy page (Google asks for one before a sign-in app can go public); edit the contact line to suit you
terms.html                plain-language terms of service (Google's Branding page asks for a link)
favicon.svg / .ico / -32.png, apple-touch-icon.png   the pixel gift-box tab and home-screen icon
supabase/schema.sql        the complete database: tables, locks, functions, permissions
tests/backend.test.sql     77 database tests (run in the Supabase SQL editor, rolls itself back)
tests/chat.test.sql        29 database tests for the Santa and giftee chat (safe to run next to real players)
tests/e2e.html             47 browser tests (drives the real page against an in-memory fake backend)
tests/run-ui-tests.sh      serves the browser tests
tests/TEST_CASES.md        every test case in plain English with its result
```

## Run your own copy (about 15 minutes)

1. **Create a Supabase project** (the free plan is enough).
2. **Create the database.** Open the SQL editor, paste all of `supabase/schema.sql`, run it. Use a new, empty project.
3. **Get the organizer key.** Run `select organizer_key from public.game_config;` and keep the value secret.
4. **Point the page at your project.** In `index.html`, set `SUPABASE_URL` and `SUPABASE_KEY` near the start of the backend section (Project settings, API: project URL and the publishable key; the publishable key is meant to be public).
5. **Try it locally.** In this folder run `python3 -m http.server 8000` and open http://localhost:8000.
6. **Set it up as the organizer.** At the bottom of the page, enter the organizer key under "Organizer?". Set the dates. **Set "Send gifts by" to the event day before drawing**: the draw refuses without it, and the sealed real names unlock on that day.
7. **Optional: Google sign-in.**
   - Google Cloud Console: create an OAuth client of type Web application, with authorized redirect URI `https://<your-project-ref>.supabase.co/auth/v1/callback`.
   - Supabase dashboard: Authentication, Providers, Google: paste the client ID and secret, enable it. Authentication, URL Configuration: set the Site URL and a redirect URL to the address where you host the page.
   - Reload the page: a "Continue with Google" option appears by itself (the page asks Supabase whether Google is enabled).
   - To make it mandatory, unlock the organizer controls and press "Require Google sign-in". The database then rejects anonymous joins and hides the player list from signed-out visitors. Players who joined anonymously keep their entry by signing in on the same device.
8. **Deploy.** Any static host works (it is a single file). Example: `vercel deploy --prod`.

## Run the tests

**Database tests** (needs your Supabase project, touches nothing permanently):
paste `tests/backend.test.sql` into the SQL editor and run it. It builds fake users and players inside one transaction and always ends with an error whose message is the report (that is how it rolls everything back). Lines start with `PASS` or `FAIL`. Expected: `77 passed, 0 failed`. It refuses to run if real players already exist.

**Chat database tests** (same way, but safe next to real players because it builds its own fake players and pairing): paste `tests/chat.test.sql` into the SQL editor and run it. The error message is the report; expected: `29 passed, 0 failed`.

**Browser tests** (no database, no network, no Google account):
```
cd tests
./run-ui-tests.sh
```
Open the printed address (the chat tests drive two people at once). The page runs the real `index.html` in iframes against an in-memory fake of the backend and finishes in about two minutes. The tab title becomes `DONE 47/47` and the table lists each case. Needs Python 3 and a desktop browser.

Both suites were green when this package was made. `tests/TEST_CASES.md` lists every case.

## Where a tester should look hardest

These are the parts that matter if something goes wrong. Please try to break them:

1. **Real names stay sealed.** Can any call, as an anonymous visitor, a player, a Google user, or someone holding the organizer key, read another player's `real_name` before the seal date? (`get_state`, `admin_reveal`, direct table access.)
2. **Seal date cannot be moved.** Try redo, changing dates, drawing again, changing the clock-dependent code path, or calling the functions with odd arguments.
3. **Matches stay private.** Can a player learn anyone else's match, or can the organizer learn matches through the page or API (outside the dashboard)?
4. **Organizer key.** It is compared with plain equality, sent in request bodies over HTTPS, stored in plain text in the database and in the organizer's localStorage. 128 bits, so guessing is impractical, but there is no rate limiting or lockout. Is that acceptable for your threat model?
5. **Anonymous identity.** Anyone who obtains a player's token (it lives in localStorage) can act as that player. There is no rate limit on joining, so someone with the link could add many junk players before the draw. The organizer can remove players.
6. **Injection and XSS.** Codenames, wishlist text and links are shown with escaping or `textContent`; links only render if they match the Shopee list. Try hostile text in every field, including very long text (there is deliberately no length limit on codename or real name).
7. **Draw fairness.** `admin_draw` described above. Check the statistical claim if you care: 500 draws with 8 players produced no self-draws, no swaps, and each person drew each other person between 50 and 87 times (about 71 expected).
8. **Concurrency.** Two wishlist edits at once, joining while a draw runs, two organizers acting together.
9. **Chat.** A thread belongs to one assignment and only its giver and receiver can use it (`chat_thread`, `chat_get`, `chat_send`). Try to read, write or guess into someone else's thread, from the organizer's side too. Both sides see each other's codename (a deliberate choice). There is no moderation because nobody but the two people can read a thread; limits are 500 characters and 20 messages a minute per side.

## Known limits and things not covered

- **A real Google login is not automated.** The browser tests use a stand-in for Google, and the database tests simulate signed-in users. The Google flow was checked by hand once. Redirect and consent screens depend on your own Google Cloud setup.
- **Real phones and other browsers are not covered.** The browser tests ran in one desktop browser at three widths.
- **No load or performance testing.** The page polls `get_state` every 8 seconds per open tab.
- **No accessibility audit** beyond using real buttons, labels and visible focus.
- **Time zone.** "Event day" is compared in the Vietnam time zone (`Asia/Ho_Chi_Minh`, in `admin_reveal`). Change it there if your team is elsewhere.
- **The project owner can see everything.** Whoever owns the Supabase project can read real names and matches in the dashboard. The seal protects against players and against the organizer using the app, not against the database owner.
- **The draw needs 3 or more players**, and joining closes once the draw has happened (redo reopens it).
