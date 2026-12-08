# Minimalist Journal

A private journal that opens to a blank page. Writing never asks for a password,
every entry is encrypted before it touches the disk (with post-quantum hybrid
encryption), and a private GitHub repository keeps your computer and your phone in
step without ever seeing a readable word.

![The editor: a date, a column of text, a word count](docs/screenshots/editor.png)

The app is written in Python with [Flet](https://flet.dev). It runs as a desktop app
on Linux, and as a write-only capture app on an Android phone (built for the Light
Phone 3).

## Installing

You need [uv](https://docs.astral.sh/uv/); it fetches Python 3.13 if you don't have it.

```bash
uv tool install --python 3.13 git+https://github.com/andrewblodgett/minimalist_journal
```

That puts a `journal` command in `~/.local/bin`. To update later, run the same command
with `--reinstall`. Run `journal` to open the app; the
first time, it asks you to choose a passphrase. Choose a long one (six random words
is a good shape): it is the only thing protecting your entries if someone copies the
encrypted files, and there is no way to recover it.

To have the app remember your key, so you only type the passphrase once per computer,
it needs a keychain: GNOME Keyring or KWallet, which most Linux desktops already run.
Without one, the app simply asks each time you open your entries.

### Bringing in entries from the first version

The old app stored entries under a different password and format. Back up the old
`test_entries/` and `saved_entries/` folders first, then:

```bash
journal import-legacy path/to/test_entries path/to/saved_entries
```

It asks for the old password, re-encrypts every entry into the new journal, reloads
each one to check it arrived intact, skips any it has already imported, and only then
offers to delete the originals. If that old password is used anywhere else, change it
there: it was once committed to this repository.

## Writing and reading

The app opens on today's page with a prompt in faint italics. Text saves itself two
seconds after you stop typing, and again whenever you leave the page. The date and
labels fade while you type and come back when you move the mouse.

Your entries need the passphrase (or the remembered key) to open. They are listed
newest first, grouped by month, and keyword search highlights every match.

![The entry list, searching for "heron"](docs/screenshots/search.png)

| Key | Where | What it does |
|---|---|---|
| Escape | page | save and go to your entries |
| Escape | entries | clear the search, or go back to a blank page |
| Ctrl+S | page | save now |
| Ctrl+N | page, entries, numbers | a new page |
| / or Ctrl+F | entries | search |
| Up, Down, Enter | entries | move through entries and open one |
| Ctrl+, | anywhere | settings |
| F11 | anywhere | full screen |
| Ctrl+Q | anywhere | quit (after a last sync) |

The daily prompt is chosen from the date, so every device shows the same one all day.
To use your own prompts, copy `src/journal/prompts.txt` into your journal folder
(`journal where` shows where that is) and edit it; it syncs like everything else.

## Numbers

"numbers" in the entry list counts everything: entries, words, streaks, a year of
writing by day and by week, which hours you write in, your most used words (with
common words like "the" left out), words you used for the first time this month, and
any single word's use month by month. Hover over any mark to see its exact value.

![The numbers view: totals, a year of writing, and when you write](docs/screenshots/numbers.png)

It also fits two classic laws of word statistics to your own writing. Zipf's law says
your r-th most used word appears about C / r^s times; Heaps' law says that after n
words you have used about K * n^b different ones. Both are straight lines on log-log
axes, fitted by least squares, with R² shown so you can see how well your writing
obeys them.

![Log-log plots of the Zipf and Heaps fits](docs/screenshots/laws.png)

`journal stats` prints the same numbers in a terminal.

## Appearance

Settings (Ctrl+,) change the theme (Black, Dim, Paper), text size, line height,
column width, and two fonts: one for your writing, and a monospace one for dates and
numbers so that figures line up. Changes show in a preview as you make them, and sync
to your other devices.

![Settings, with a live preview](docs/screenshots/settings.png)

The bundled fonts are IM Fell Great Primer (the default for writing), Newsreader,
iA Writer Quattro and Mono, the five Monaspace variants (Xenon is the default for
details), DM Mono and IBM Plex Mono, all under the SIL Open Font License (see
`src/journal/assets/fonts/licenses`). To use your own, put `.ttf` or `.otf` files in the
fonts folder that `journal where` shows; they appear in settings on that computer.

Every theme's text colors are tested to keep at least the 4.5:1 contrast that WCAG
asks for body text.

## Syncing through GitHub

Sync uses a private GitHub repository as a mailbox for encrypted files. GitHub stores
ciphertext only; it can see how many entries you have and when you sync, but not what
they say.

1. Create an empty **private** repository, for example `journal-vault`.
2. Create a [fine-grained personal access token](https://github.com/settings/personal-access-tokens)
   with access to that one repository and the permission **Contents: read and write**.
3. Run, with your own user name:

```bash
journal sync-setup your-name/journal-vault
```

It asks for the token, stores it in your keychain (or tells you to set
`JOURNAL_GITHUB_TOKEN` if there is no keychain), and syncs. From then on the app
syncs when it opens, when you go to your entries after writing, every fifteen minutes,
and when you quit. `journal sync` syncs from a terminal.

On a second computer, run the same `journal sync-setup` before anything else: it
brings the whole journal down, and your passphrase opens it there.

If the same entry was edited on two devices between syncs, both versions are kept,
so nothing is ever silently lost.

## The phone

On the phone the app is write-only. It holds the journal's public key and a token,
never the key that decrypts, so a lost phone gives away nothing you have written:
revoke its token on GitHub and it can no longer even add entries.

![Capture mode on a phone-sized screen](docs/screenshots/phone.png)

You write, the page is sealed at every pause, and "done" files the entry and gives you
a fresh page. Finished entries wait in an outbox until the phone is online, go to
GitHub in one commit, and are then deleted from the phone. The phone downloads only
your settings and prompts, so it looks like your desktop and shows the same prompt.

To set it up, after sync works on your computer:

```bash
journal pair-phone
```

This writes `journal-pairing.json`. Give the phone its own token when asked, so you
can revoke it separately. Copy the file to the phone, choose it on the app's pairing
screen, then delete it from both devices (it contains the token).

Building the app needs a Java 17 JDK and the Android SDK; `flet build` fetches
Flutter itself. With the phone connected by USB:

```bash
scripts/build_apk.sh --spike --install
```

builds a small test app first. It checks, on the phone itself, that the encryption
library has ML-KEM, that HTTPS to GitHub works, and that storage survives a restart;
read the results with `adb logcat -d | grep journal-spike`. If they pass:

```bash
scripts/build_apk.sh --install
```

You can try capture mode on a computer with `journal --capture`.

## Reminders

`journal remind` shows today's prompt as a desktop notification, unless you have
already written today. To get it every evening at nine, install the systemd user
timer in `contrib/systemd` (the files explain how, and how to change the time).

## Export and backup

```bash
journal export ~/journal-markdown
```

writes every entry as a Markdown file with its dates in front matter. The output is
plain text, so keep it somewhere private.

```bash
journal backup ~/Backups
```

zips the encrypted journal, which is safe to store anywhere and needs your passphrase
to read. With sync on, the GitHub repository's history is a second backup.

## How the encryption works

Entries are encrypted with a public key, which is why writing never needs the
passphrase: the computer and the phone both hold the public key, and only the private
key can decrypt.

The key exchange is X-Wing, an IETF draft that combines ML-KEM-768 (the NIST
post-quantum standard, FIPS 203) with X25519, and hashes both shared secrets together
with SHA3-256. It stays secure as long as either half does: ML-KEM against a future
quantum computer, X25519 against a break in the much newer lattice scheme. Each entry
gets a fresh shared secret, which HKDF-SHA256 turns into a ChaCha20-Poly1305 key; the
entry's id is bound in as associated data, so entries cannot be swapped or altered
undetected.

The private key is a 32-byte seed, stored in `vault.json` encrypted under a key
derived from your passphrase with Argon2id (64 MiB of memory, 3 passes), which makes
each guess at your passphrase slow and expensive. The X-Wing code is tested against
vectors from an independent implementation (@noble/post-quantum).

| Threat | Protected? |
|---|---|
| Someone copies the encrypted files and waits for a quantum computer | Yes: ML-KEM-768 and 256-bit symmetric keys |
| ML-KEM turns out to be broken classically | Yes: the X25519 half still holds |
| Someone guesses your passphrase from `vault.json` | Only as strong as the passphrase; Argon2id makes each guess costly |
| A lost or stolen phone | It holds no decryption key; revoke its token |
| Malware running as you on your computer | No: it could read the remembered key or your keystrokes |
| Someone with the public key and repository access adds fake entries | No: encryption gives secrecy, not proof of who wrote an entry |
| GitHub learning when and how much you write | No: commit times and entry counts are visible |

## Developing

```bash
uv sync
```

```bash
uv run pytest
```

```bash
uv run ruff check . && uv run ruff format --check .
```

To time the parts that grow with the journal (loading, the entry list, the Numbers
report) on invented journals of 247 and 3,650 entries:

```bash
uv run python scripts/benchmark.py
```

The code is in `src/journal`. The modules below the UI (`crypto`, `vault`, `entry`,
`sync`, `capture`, `stats`, `search`, `export`, `legacy`) are plain Python with no Flet
in them, and the tests exercise them directly, including whole syncs against an
in-memory GitHub. The views in `src/journal/ui` are thin layers over them. The bundled
fonts were built from Fontsource with `scripts/build_fonts.py`.
