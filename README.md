# Minimalist Journal

A private journal that opens to a blank page. Writing never asks for a password,
every entry is encrypted before it touches the disk (with post-quantum hybrid
encryption), and a private GitHub repository keeps your computers and your phone
in step without ever seeing a readable word.

![The Write page: the entry list, a date, a prompt, a column of text](docs/screenshots/write.png)

It is one Flutter app: the journal on Linux, and a write-only capture app on an
Android phone.

## Installing

```bash
curl -fsSL https://raw.githubusercontent.com/andrewblodgett/minimalist_journal/main/install.sh | sh
```

That downloads the latest build into `~/.local/share/minimalist-journal/app` and
adds Journal to your applications. Run the same line to update. Your journal lives
next to the app, in `~/.local/share/minimalist-journal/vault`, and an update never
touches it.

The first time it opens, it asks for a passphrase. Choose a long one (six random
words is a good shape): it is the only thing protecting your entries if someone
copies the encrypted files, and nothing can recover it. If entries from the very
first version of the app are still on this computer, it offers to bring them in.

If you used the Python version of this app, the new one opens the same journal as
it is. Remove the old one with `uv tool uninstall minimalist-journal`.

## Writing

There are three pages, Write, Numbers and Settings, under one bar that never
changes, and their content sits in one column, as wide as Settings → Text →
Column width makes it (35 to 120 characters), or drag the column's right edge on
any page. The list of entries stays out of sight until the pointer
reaches the window's left edge, when it slides out over the page; Ctrl+B, or the
button in the page's corner, keeps it out, with the text beside it. While the journal is
locked the passphrase field lives there, hidden the same way, and the bar says "locked":
click that to bring out the field with the cursor in it. Text saves itself two seconds after you stop typing.
An entry can be changed for a day after you start it; after that it is the record
of its day and opens read-only, though you can still copy from it or delete it. You
can also add to it: a later note goes under the text with its own date, and can be
taken back for a day. A
deleted entry waits in Settings → Recently deleted for 30 days. If the disk is full or
a save fails for some other reason, the bar says so, the text stays where it is, and
the app keeps trying and will not close without asking. Each entry is stamped
with the time and with where you wrote it; the stamp sits under the date, and
clicking it lets you correct it.

When you wrote on the same day of an earlier year, the sidebar says so in one line
above the list, and clicking it (or Ctrl+Shift+D) lists those entries.

While you type, everything around the text fades: the sidebar, the word count, the
scrollbar and the top bar. Moving the mouse brings them back. Settings → Writing can
keep the top bar from fading, and can turn on typewriter scrolling, which keeps the
line you are typing halfway down the window and moves the text up past it, a line at
a time, instead of letting your writing sink to the bottom edge.

The keys are the ones VS Code uses. The ones you will reach for most:

| Keys | Does |
|---|---|
| Ctrl+N, Ctrl+S, Ctrl+W | new entry, save now, close the entry |
| Ctrl+P | go to an entry, by date or by its words |
| Ctrl+Shift+P | every command, with its keys |
| Ctrl+B | pin the entry sidebar beside the text, or unpin it |
| Ctrl+F, Ctrl+Shift+F | find in this entry, search all entries |
| Ctrl+Shift+R | entries close in meaning to this one |
| Ctrl+Shift+D | entries from this day in earlier years |
| Ctrl+G | go to a date |
| Ctrl+PageUp, Ctrl+PageDown | newer and older entry |
| Ctrl+1, Ctrl+2, Ctrl+, | Write, Numbers, Settings |
| Ctrl+= and Ctrl+- | bigger and smaller text |
| Alt+Up, Alt+Down, Ctrl+Shift+K | move a line, delete a line |
| Tab, Ctrl+Right, Esc | take the suggested words, take one of them, hide them |
| Ctrl+. | fixes for the underlined word before the caret |
| Ctrl+K Ctrl+S | all the shortcuts |

## Spelling and suggestions

When a space or a new line follows a plain slip ("teh", "dont", "i"), the slip is
fixed; Backspace or Ctrl+Z straight after puts back what you typed and leaves that
word alone. A word that looks wrong without an obvious fix gets a wavy underline
instead, and Ctrl+. or a right-click lists the likeliest fixes. At the end of the
text, the likely rest of the word you are typing shows faintly after the caret, and
after a phrase you often write, the words that usually follow it.

It all runs on your computer. The bundled word list ([SCOWL](http://wordlist.aspell.net/)
for which words exist, [wordfreq](https://github.com/rspeer/wordfreq) for how common
they are) is combined with counts of the words and phrases in your own entries,
learned in memory while the journal is unlocked and forgotten when it locks. Settings →
Writing turns either part off.

## Search filters

The sidebar's search also takes filters, mixed with words or alone. The line under the
field says how they were read.

| Type | Finds |
|---|---|
| `in:october`, `in:2025`, `in:"october 2025"` | entries from that month or year |
| `on:2026-10-05`, `on:yesterday` | entries from that day |
| `since:2026-09`, `after:2026-09`, `before:2026-09` | from its start on, after its end, before its start |
| `mood<=2`, `sleep>7`, `mood=3` | a scale or number tracker with such an answer |
| `exercised:yes`, `exercised:no` | a checkbox; "no" counts from the first time you checked it |
| `weather:rain` | a choice or a short answer |

So `tired mood<=2 in:october` finds the low days of October when you wrote "tired".
Write a tracker's name without its spaces or with hyphens (`hours-of-sleep>7`), or only
its start when no other tracker starts the same.

## Searching by meaning

Searching in the sidebar (Ctrl+Shift+F) lists the entries with your words first,
then, under "Close in meaning", entries about the same thing in other words: "tired
of my job" can find the day you wrote "the deadline wore me down". Each of those shows
the part of the entry that matched.

Nothing appears beside your writing unless you ask. Ctrl+Shift+R (or "Entries close
in meaning to this one" in the command palette) lists, in the sidebar, the entries
about the same thing as the open one, closest first, so you can follow a thread back
through the journal: the night before an interview leads to the week a deadline
moved and the thesis meeting. An entry with nothing clearly like it lists none. The
list goes away when the sidebar does.

This uses [gte-small](https://huggingface.co/thenlper/gte-small), a small language
model (a 12-layer transformer, 33 million weights) that turns a passage into a list
of 384 numbers so that passages about similar things get similar lists. It runs on
your computer, in a background thread, and nothing is sent anywhere. After you
unlock, it reads entries that are new or changed (about a second for a long entry)
and keeps the numbers in a file sealed with your journal's key, so the next unlock
only reads what changed. Locking drops them from memory. Settings → Search turns it
off and says how far it has got.

The model is not in this repository. The release build includes it, and
`dart run tool/build_search_model.dart` makes it for your own builds: it downloads
a pinned version, checks its SHA-256, and stores the weights in 8 bits (34 MB
instead of 130). A build without it works the same, minus this search.

## Where you wrote

On the phone the stamp comes from GPS. On a computer it comes from the desktop's
location service when it can say, and otherwise from the home spot you set in
Settings by clicking a map. A stamp is written once, when the entry is started, so
changing home later never moves old entries. If you seem to be far from home, a
quiet line under the editor offers to update it, and Settings can move the
home-stamped entries of any span of days to the right spot, for the month you
forgot to.

The stamp names the nearest town ("Boulder, CO", or "near Estes Park, CO" when it is
over 10 km away), looked up in a list of 170,000 towns that comes with the app, so no
one is asked where you are. Rest the pointer on it for the coordinates, which are
what is kept.

## Trackers

Settings → Trackers lets you add your own questions to the bottom of each new
entry: a checkbox, a scale, a number with a unit, a short answer, or a choice.
Renaming a question keeps its history, and archiving one hides it from new entries
without touching old ones. A scale can say what its numbers mean ("1 = awful, 3 = an
ordinary day, 5 = great"), which is shown beside it in every entry so that a 3 stays a
3 over the months. The phone shows your questions too, and so does a locked journal, once
it has been unlocked on that computer.

## Numbers

![The Numbers page: totals, a year of writing, and when you write](docs/screenshots/numbers.png)

The Numbers page counts entries, words and streaks, draws a year of writing by day
and which hours you write in, sums up each tracker, and lists your most used words,
the words new this month, and any one word's use over time. It fits Zipf's law and
Heaps' law to your own writing on log-log axes. Hover over any mark for its value.

"Trackers together" looks for trackers that move together on the same day, or with one
a day behind the other: "When “Hours of sleep” is higher, “Mood” tends to be higher the
next day." It uses Spearman's rank correlation, which asks only whether one tends to
rise with the other, not whether they follow a straight line. Good and bad days come in
runs, so two unrelated trackers can look tied for weeks, and the usual formula for p,
which takes each day as independent, is fooled by that. Here p comes from shuffling
whole weeks of one tracker thousands of times and counting how often chance does as
well, stopping early for a pair that chance keeps matching. Because many pairs are
tried at once, the bar rises with their number (Holm's correction), and so does the
number of shuffles. A pair needs at least 56 days. None of this says what causes what.

Zipf's exponent is fitted by maximum likelihood to how many words you use n times,
following [Clauset, Shalizi and Newman](https://arxiv.org/abs/0706.1062), because a
straight line drawn through a log-log plot gives biased exponents and an R² near 1 even
for data that follows no power law. The p beside it is how often made-up data that does
follow the law fits it as badly as yours: below 0.1, yours probably does not. A high p
is not proof, since other long-tailed curves, such as a lognormal, can pass too.

![The map of where you wrote, zoomed in on Boulder and Denver](docs/screenshots/map.png)

It also maps where you wrote, drawn entirely offline. Scroll or pinch to zoom, drag
to move; click a dot to list those entries in the sidebar.

## Syncing through GitHub

Sync uses a private GitHub repository as a mailbox for encrypted files. GitHub
stores ciphertext only: it can see how many entries you have and when you sync,
not what they say.

1. Create an empty **private** repository, for example `journal-vault`.
2. Create a [fine-grained personal access token](https://github.com/settings/personal-access-tokens)
   with access to that one repository and the permission **Contents: read and write**.
3. In Settings → Sync, enter the repository and the token.

The token is kept in your keyring. From then on the journal syncs when it opens, a
minute after you stop writing, every fifteen minutes, and when you close it; the
status at the right of the bar says how it went, and clicking it syncs now. On a
second computer, choose "Already keeping this journal on another computer?" the
first time it opens.

If the same entry was edited on two devices between syncs, both versions are kept.
An entry deleted on one computer goes to Recently deleted on the others. When more
than a few entries are missing from GitHub at once, sync stops and asks whether you
deleted them: if you did not, it can send them again. The journal's own files (its key,
settings and tracker questions) are never deleted because GitHub lost them.

## The phone

![The phone app: the date, a GPS stamp, a prompt, the text and the trackers](docs/screenshots/phone.png)

The phone can only add entries. It holds the journal's public key and a token,
never the key that decrypts, so a lost phone gives away nothing you have written.
Its token can still write to the repository, though, so revoke it on GitHub soon.

Install `journal.apk` from the [latest release](https://github.com/andrewblodgett/minimalist_journal/releases/tag/latest).
Then, with sync working on your computer, choose Settings → Phone → "Show the
pairing code" and tap "Scan the pairing code" in the app. The scanner is built into
the app (ZXing), so it needs no Google Play services. Hide the code once the phone
says it is paired: it holds the token. The code pins the journal's key by its
SHA-256, and the phone fetches the key from your sync repository and keeps it only
if the digest matches, so it needs to be online once to pair.

Without a camera, choose "Write a pairing file" instead, copy the file to the phone,
and tap "Use a pairing file". Delete the file from both afterwards.

You write, the page is sealed at every pause, and Done files the entry and gives
you a fresh page. Finished entries wait on the phone until it is online, go to
GitHub together, and are then deleted from the phone. The phone downloads only your
settings, prompts and tracker questions, so it looks like your computer and asks the
same prompt.

## Appearance

On COSMIC, the journal looks like COSMIC's own apps: its colors, frosted glass, font,
density and roundness are the ones in COSMIC's settings, and change with them. Settings →
Look can choose one of thirteen themes instead, or a light and a dark one that follow
your desktop, each with its accent color, glass and interface font. The phone has no
COSMIC to follow, so there it is light or dark as the phone is.

Settings → Text changes the font of your writing and the one for figures, the text
size, line height and column width. Every theme's text keeps at least the 4.5:1
contrast WCAG asks of body text, except on glass, where a bright wallpaper can bring
it lower. Your own `.ttf` and `.otf` files in
`~/.local/share/minimalist-journal/fonts` appear in the font menus.

## Also in Settings

A daily reminder (a notification at an hour you choose, unless you have already
written that day), going back to deleted entries, changing the passphrase, remembering
it on this computer, and exporting every entry as Markdown.

The journal can also lock itself, after 5, 15 or 60 minutes without use or when the
computer goes to sleep. Both are off until you turn them on, and are set for each
computer. What you were writing is saved first, and if it cannot be saved the journal
stays open and tries again.

## How the encryption works

Entries are encrypted with a public key, which is why writing never needs the
passphrase: the computer and the phone both hold the public key, and only the
private key can decrypt.

The key exchange is X-Wing, an IETF draft that combines ML-KEM-768 (the NIST
post-quantum standard, FIPS 203) with X25519, and hashes both shared secrets
together with SHA3-256. It stays secure as long as either half does: ML-KEM against
a future quantum computer, X25519 against a break in the much newer lattice scheme.
Each entry gets a fresh shared secret, which HKDF-SHA256 turns into a
ChaCha20-Poly1305 key; the entry's id is bound in as associated data, so entries
cannot be swapped or altered undetected.

The private key is a 32-byte seed, stored in `vault.json` encrypted under a key
derived from your passphrase with Argon2id (64 MiB of memory, 3 passes), which
makes each guess at your passphrase slow and expensive. The tracker questions are
encrypted with a separate key derived from the seed. The phone holds that key, and so
does each computer you have unlocked the journal on, so they can show the questions but
still not read an entry. The X-Wing code is tested against vectors from an independent
implementation (@noble/post-quantum), and against a journal written by the earlier
Python version.

| Threat | Protected? |
|---|---|
| Someone copies the encrypted files and waits for a quantum computer | Yes: ML-KEM-768 and 256-bit symmetric keys |
| ML-KEM turns out to be broken classically | Yes: the X25519 half still holds |
| Someone guesses your passphrase from `vault.json` | Only as strong as the passphrase; Argon2id makes each guess costly |
| A lost or stolen phone | It holds no key that reads entries, only your tracker questions; revoke its token |
| Someone reads the files on your computer while the journal is locked | They can read your tracker questions, but no answers or entries |
| Someone with a stolen token deletes or overwrites what is on GitHub | Mostly: your computers ask before following a large deletion and keep deleted entries for 30 days, and the repository's history keeps every earlier version. An entry they overwrite is replaced on your computers too, until you restore it from that history |
| Someone who knew your passphrase before you changed it | No, if they can read the repository: its history keeps the key wrapped with the old passphrase |
| Someone sits down at your unlocked computer | Only once the journal has locked, which it does by itself if you ask it to. If this computer remembers the passphrase, reopening the journal unlocks it |
| Malware running as you on your computer | No: it could read the remembered key or your keystrokes |
| Someone with the public key and repository access adds fake entries | No: encryption gives secrecy, not proof of who wrote an entry |
| GitHub learning when and how much you write | No: commit times and entry counts are visible |

## Developing

You need [Flutter](https://docs.flutter.dev/get-started/install/linux) and, for the
Linux build, `clang cmake ninja-build pkg-config libgtk-3-dev libwayland-dev`.

```bash
flutter test
```

```bash
flutter analyze && dart format -l 100 lib test tool
```

```bash
flutter run -d linux
```

The code is in `lib`. `lib/core` is everything but the interface (encryption, the
vault, sync, the phone's outbox, search, stats). It uses no widgets, and the tests
exercise it directly, including whole syncs against a fake GitHub served on localhost.
Sync is in four parts: `sync_plan.dart` decides what should happen, `github.dart` talks
to GitHub, `sync_state.dart` remembers the last sync, and `sync.dart` carries it out.
`lib/platform` talks to the system (the window, GeoClue, the keyring, Android), and
`lib/ui` is the interface, built on Flutter's widgets layer without Material. The
look, the window and the common widgets are [cosmic_kit](packages/cosmic_kit)'s, a
package made to be shared with my other apps; the Android side is one small file, `MainActivity.kt`.

Every push runs the checks on GitHub; a push to main also builds both apps and puts
them on the `latest` release. The phone app is released only when it can be signed
with the journal's own key (the `ANDROID_KEYSTORE` and `ANDROID_KEYSTORE_PASSWORD`
repository secrets), because Android installs an update only over an app signed
with the same key.

Four tools in `tool/` made files that are committed, one makes the search model
at build time, and one measures:

| Tool | Does |
|---|---|
| `build_fonts.dart` | downloads the bundled fonts from Fontsource |
| `build_map.dart` | downloads Natural Earth's shapes and simplifies them into `assets/map` |
| `build_places.py` | writes the list of towns, `assets/places.tsv.gz`, from GeoNames |
| `make_accent_folds.py` | writes the accent table the search tokenizer uses, `lib/core/accent_folds.dart` |
| `build_search_model.dart` | downloads gte-small and converts it into `build/search-model` |
| `benchmark.dart` | times unlocking, loading, search and the Numbers report on invented journals |

`tool/search_model` holds what chose the model: `compare.py` scored six small
models on invented entries with labelled queries (`test/data/search_quality.json`),
and `reference.py` wrote the outputs the Dart port is tested against. With the
model built, `flutter test` also checks the Dart tokenizer and transformer against
them.

## Credits

The bundled fonts are under the SIL Open Font License (see `assets/fonts/licenses`).
The map is drawn from [Natural Earth](https://www.naturalearthdata.com), which is in
the public domain. The towns are from [GeoNames](https://www.geonames.org), under
[CC BY 4.0](https://creativecommons.org/licenses/by/4.0/), reduced to their names,
regions and coordinates. The search model, gte-small, is by Zehan Li, Xin Zhang, Yanzhao
Zhang, Dingkun Long, Pengjun Xie and Meishan Zhang (Alibaba DAMO Academy), under the
MIT license, which the build puts beside it.
