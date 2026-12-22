# Secret Santa: test cases and results

Last run: 2026-12-22 against the live database (rolled back) and the app page.

**Result: browser tests 47 of 47 pass; chat database tests 29 of 29 pass (run against the live project inside a rolled-back transaction). Main database suite: 74 passed in one run before the draw-consistency commit; the 3 cases added for it (B54, B55, B62b) and the 7 changed functions were later checked in a separate rolled-back run on a database with real players (15 of 15). Running all 77 main cases together on an empty database has not been done yet; please do that first.**

## What was not tested
- A real Google login. It needs a person's Google account, so the Google flows are tested with a stand-in login (browser tests) and with simulated signed-in users inside the database (database tests). Do one real sign-in yourself.
- Real phones and other browsers. The browser tests ran in one desktop browser at three widths.

## How to run again
- **Database tests** (`backend.test.sql`): paste the whole file into the Supabase SQL editor and run it. It always ends with an error whose message is the report (that is how it rolls everything back). It refuses to run if real players exist.
- **Browser tests** (`e2e.html`): put `e2e.html` and a copy of the live `index.html` renamed to `app.html` in one folder, serve it (for example `python3 -m http.server`), open `e2e.html`. The title becomes DONE n/35 when finished.

## Bugs the tests found and what was done
| # | Bug | Fix |
|---|-----|-----|
| 1 | A look-alike link such as https://shopee.vn.evil.com was accepted as a Shopee link by the database | Database now allows only real Shopee domains (shopee.vn, shp.ee, regional sites). Verified with 20 sample addresses |
| 2 | The page made the same mistake, so an unsafe link already stored would still have been shown as a button | Page uses the same fixed domain list |
| 3 | Two quick wishlist changes in a row: the second was silently dropped | Wishlist changes now run one after another, each based on the latest list |
| 4 | After saving, some screens (for example the organizer player count) could briefly show stale data | The page now waits for the refreshed data before finishing |

## Database tests (backend.test.sql)
| ID | Case | Result |
|----|------|--------|
| B01 | anonymous join works while Google is not required | PASS |
| B02 | duplicate codename rejected ignoring case and spaces | PASS |
| B03 | codename equal to real name rejected | PASS |
| B04 | blank codename rejected | PASS |
| B05 | blank real name rejected | PASS |
| B06 | very long codename (560 chars) and real name (600 chars) accepted, no length limit | PASS |
| B07 | same browser cannot join twice | PASS |
| B10 | ten wishlist items accepted | PASS |
| B11 | eleventh item rejected | PASS |
| B12 | item text over 80 characters rejected | PASS |
| B13 | empty item rejected | PASS |
| B14 | non-Shopee link rejected | PASS |
| B15 | plain http Shopee link rejected | PASS |
| B16 | look-alike domain shopee.vn.evil.com rejected | PASS |
| B16b | shopee.evil.com rejected | PASS |
| B16c | credentials trick shopee.vn@evil.com rejected | PASS |
| B17 | Shopee URL hidden in a query string rejected | PASS |
| B18 | shopee.vn, shp.ee, regional Shopee and no-link items accepted | PASS |
| B19 | editing replaces the list | PASS |
| B20 | stranger cannot set a wishlist | PASS |
| B21 | get_state never contains another player's real name | PASS |
| B22 | a player sees only their own real name | PASS |
| B23 | get_state never leaks other players tokens | PASS |
| B24 | anonymous visitors cannot read the players table | PASS |
| B25 | anonymous visitors cannot read the organizer key | PASS |
| B26 | anonymous visitors cannot read assignments | PASS |
| B27 | anonymous visitors cannot write the config directly | PASS |
| B30 | draw needs the organizer key | PASS |
| B31 | reveal needs the organizer key | PASS |
| B32 | settings need the organizer key | PASS |
| B33 | removing a player needs the organizer key | PASS |
| B34 | redo needs the organizer key | PASS |
| B35 | the Google switch needs the organizer key | PASS |
| B36 | is_organizer accepts only the real key | PASS |
| B40 | draw refused with fewer than 3 players | PASS |
| B41 | draw refused without a gift/event date | PASS |
| B42 | draw succeeds with 5 players and a date | PASS |
| B43 | exactly one assignment per player | PASS |
| B44 | everyone receives exactly one gift | PASS |
| B45 | nobody draws themselves | PASS |
| B46 | the draw is one single cycle of 5 so nobody can swap in pairs (cycle length ' // cyc_steps // E') | PASS |
| B47 | a player sees their own match | PASS |
| B48 | get_state shows no one else's match | PASS |
| B49 | joining after the draw refused | PASS |
| B50 | leaving after the draw refused | PASS |
| B51 | removing players after the draw refused | PASS |
| B52 | after the draw the title can change but the dates stay locked | PASS |
| B53 | the seal date was fixed to the gift date at the draw | PASS |
| B54 | drawing again while names are already drawn is refused | new |
| B55 | the page can see when the round was drawn (drawn_at) | new |
| B60 | names stay sealed before the event date | PASS |
| B61 | a refused attempt does not mark the list as opened | PASS |
| B62 | redo plus a new earlier date cannot move the seal date | PASS |
| B62b | a new draw after a redo gets a newer drawn_at, so open pages notice the new round | new |
| B63 | still sealed after that cheating attempt | PASS |
| B64 | on the event date the organizer gets 5 names with who gifts to whom | PASS |
| B65 | opening the list is recorded | PASS |
| B66 | players can see that the list was opened | PASS |
| B70 | redo clears every match and reopens joining | PASS |
| B71 | organizer can remove a player before the draw | PASS |
| B72 | a player can leave before the draw | PASS |
| B73 | a player can edit their profile | PASS |
| B74 | editing into someone elses codename rejected | PASS |
| B75 | editing the codename to the real name rejected | PASS |
| B80 | signed-out visitors see no players when Google is required | PASS |
| B81 | joining without Google refused when required | PASS |
| B82 | a signed-in Google user can join | PASS |
| B83 | the player is linked to the Google account | PASS |
| B84 | a brand-new device with the same Google account finds the same player | PASS |
| B85 | editing the wishlist from another device works | PASS |
| B86 | one Google account cannot create a second player | PASS |
| B87 | a leaked device token cannot be used by a different Google account | PASS |
| B88 | link_google tolerates a token with no player | PASS |
| B89 | link_google refuses anonymous callers | PASS |
| B90 | an early anonymous player keeps their entry by signing in on their device | PASS |
| B91 | the old anonymous token stops working once Google is required | PASS |
| B92 | organizer can switch the Google requirement off | PASS |

## Browser tests (e2e.html)
| ID | Case | Result |
|----|------|--------|
| U01 | Front page shows title, join deadline and budget, and has no "Send gifts by" card | PASS |
| U02 | Join button is disabled until the promise box is ticked, and the box has the right wording | PASS |
| U03 | Join form validates blank names and a codename that looks like the real name | PASS |
| U04 | Very long codename and real name are accepted and do not break the layout on a phone | PASS |
| U05 | A taken codename shows a friendly error, ignoring case and spaces | PASS |
| U06 | After joining: player card, wishlist and mission cards appear and the join form goes away | PASS |
| U07 | Wishlist: add items, counter updates, empty text is refused | PASS |
| U08 | Shopee link: pasted link or whole share text becomes a button that opens safely | PASS |
| U09 | Shopee link: other websites and look-alike addresses are refused before saving | PASS |
| U10 | Wishlist is capped at 10 items and the form locks, but an existing item can still be edited | PASS |
| U11 | Editing a wishlist item: load, save, add and clear a link, cancel, Escape | PASS |
| U12 | Removing wishlist items; removing while editing leaves edit mode | PASS |
| U13 | Editing the profile: real name is pre-filled, the promise box only appears when the codename changes | PASS |
| U14 | Leaving the game takes two clicks and brings the join form back | PASS |
| U15 | Organizer area: wrong key refused, right key unlocks, lock hides it again, key is never shown | PASS |
| U16 | Organizer can change title, welcome text and budget, and the front page updates | PASS |
| U17 | Draw needs 3 players, locks the dates, and closes joining for newcomers | PASS |
| U18 | Mission: locked before the draw; after it, reveal shows the match and their wishlist with Shopee links; hide works | PASS |
| U19 | Sealed names: locked before the draw, warning, refused before event day, list on event day, players are told | PASS |
| U20 | Redo the draw takes two clicks, clears matches and reopens joining | PASS |
| U21 | Organizer can remove a player before the draw (two clicks) | PASS |
| U22 | Google required and signed out: only the sign-in card shows, with the exact sentence | PASS |
| U23 | Google required but not enabled in Supabase: button disabled with a clear message | PASS |
| U24 | Signed in with Google: game opens, real-name box is pre-filled from the Google name, entry is saved against the account | PASS |
| U25 | Same Google account on a second device sees the same player and wishlist, and can edit it | PASS |
| U26 | Signing out clears this device and signs out of Google | PASS |
| U27 | Organizer can turn the Google requirement on only when Google is enabled | PASS |
| U28 | Malicious text in names and wishlist is shown as text, never run | PASS |
| U29 | A Shopee link already stored in the database is only shown if it is a safe Shopee address | PASS |
| U30 | No animations or transitions anywhere | PASS |
| U31 | Plaid side bars show on wide screens and hide on narrow ones | PASS |
| U32 | Other players real names never reach the page | PASS |
| U33 | If the server is unreachable the page shows a clear error instead of breaking | PASS |
| U34 | Changes by other people appear without reloading the page | PASS |
| U35 | An early anonymous player keeps their entry after Google becomes required | PASS |
| U36 | Pixel buddy picker offers 19 distinct buddies, and the newest one can be chosen and is saved | PASS |
| U37 | The mission card shows the budget only: no "Send by" tag or date, before or after revealing | PASS |
| U38 | Chat is hidden before the draw, then appears for both the Santa and the giftee with two tabs | PASS |
| U39 | A message from the Santa reaches the giftee as "your Secret Santa" (never the codename), and the reply comes back | PASS |
| U40 | The new-message dot and "new" tag show on the other tab and clear once it is opened, and stay cleared after a reload | PASS |
| U41 | Typing rules: Enter sends, Shift+Enter keeps a new line, blank is ignored, over 500 characters is refused with a clear message | PASS |
| U42 | Sending more than 20 messages in a minute shows a friendly slow-down message and keeps the text | PASS |
| U43 | Hostile text in a message is shown as plain text and never runs | PASS |
| U44 | Codenames: the giftee never sees the Santa codename anywhere in the chat card; the Santa sees the giftee codename only after pressing Reveal | PASS |
| U45 | Each chat keeps its own unsent draft, and a message goes only to the thread it was written in | PASS |
| U46 | Redoing the draw removes the chat: the card hides and old messages are gone when a new draw starts | PASS |
| U47 | If sending fails the text is kept with a clear message, and sending works again once the server is back | PASS |
| U48 | Hide/Show other players button on the player list | PASS |
| U49 | The hide choice is remembered after reloading, and the button is hidden when you are alone | PASS |
| U50 | The player list gives no sign of which entry is mine (no highlight, no "You") | PASS |
| U51 | Google sign-in uses the implicit flow, so it still works when sign-in finishes in a different browser than it started in (phones) | PASS |
| U52 | Inside a chat-app browser the sign-in card explains how to open the link in Chrome or Safari; normal browsers do not see the note | PASS |
| U53 | My player card is collapsed by default, a button shows and hides it, and a reload hides it again | PASS |

## Chat database tests (chat.test.sql)
| ID | Case | Result |
|----|------|--------|
| C01 | a player without a match has no chat | PASS |
| C02 | a player without a match cannot send | PASS |
| C03 | a stranger with a made-up token is refused | PASS |
| C04 | an unknown thread name is refused | PASS |
| C05 | a Santa can send; the text is trimmed and stored exactly otherwise | PASS |
| C06 | the giftee sees the message as theirs=false and is NOT told the Santa's codename | PASS |
| C07 | the Santa sees the giftee's reply, from the giftee's codename | PASS |
| C08 | asking for messages after an id returns only the newer ones | PASS |
| C09 | B's other thread (B gifts C) does not contain A and B's messages | PASS |
| C10 | C reading as giftee sees only the B-C thread, which is empty | PASS |
| C11 | C reading as Santa sees only the C-A thread, which is empty | PASS |
| C12 | nobody outside the A-B pair can read the A-B messages | PASS |
| C13 | a blank message is refused | PASS |
| C14 | a message over 500 characters is refused | PASS |
| C15 | exactly 500 characters is accepted | PASS |
| C16 | the 21st message within a minute is refused | PASS |
| C17 | the limit is per side, so the giftee can still reply | PASS |
| C18 | B's state marks new messages from B's Santa and none from B's giftee | PASS |
| C19 | A's state marks new messages from A's giftee and none from A's Santa | PASS |
| C20 | C has no new messages in either thread | PASS |
| C21 | get_state carries only message ids, never message text | PASS |
| C22 | anonymous visitors cannot read the chat table | PASS |
| C23 | signed-in users cannot read the chat table directly either | PASS |
| C24 | the internal chat_thread helper cannot be called from outside | PASS |
| C25 | no organizer function can read or write chat messages | PASS |
| C26 | with Google required, a device token alone cannot read chat | PASS |
| C27 | with Google required, the signed-in account reads its chat from any device | PASS |
| C28 | there are messages before the redo | PASS |
| C29 | redoing the draw deletes every chat message | PASS |
