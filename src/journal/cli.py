"""The `journal` command. With no arguments it opens the app; the subcommands cover setup
and the occasional admin task that is clearer in a terminal than behind a button."""

from __future__ import annotations

import argparse
import getpass
import shutil
import subprocess
import sys
from collections.abc import Sequence
from datetime import date, datetime
from pathlib import Path

import httpx

from journal import crypto, keychain
from journal.capture import Pairing
from journal.config import Config, config_path, load_config, save_config, user_fonts_dir
from journal.entry import Entry, now_local
from journal.export import backup_zip, export_markdown
from journal.files import write_atomic
from journal.legacy import fingerprint, scan_legacy
from journal.prompts import load_prompts, prompt_for
from journal.stats import Report, report
from journal.sync import (
    TOKEN_ENV,
    GitHubRemote,
    SyncError,
    configured_remote,
    github_token,
    sync_vault,
)
from journal.vault import UnlockedVault, Vault, VaultError

MIN_PASSPHRASE_LENGTH = 8
RECOMMENDED_PASSPHRASE_LENGTH = 20
UNLOCK_ATTEMPTS = 3


class Console:
    """Terminal input and output. Tests swap in a scripted version."""

    def say(self, text: str = "") -> None:
        print(text)

    def secret(self, prompt: str) -> str:
        return getpass.getpass(prompt)

    def confirm(self, question: str) -> bool:
        return input(f"{question} [y/N] ").strip().lower() in {"y", "yes"}


class CommandError(Exception):
    """A problem to report in one line, without a traceback."""


# --- shared steps ---


def open_vault(root: Path) -> Vault:
    if not Vault.exists(root):
        raise CommandError(f"There is no journal at {root} yet. Create one with: journal init")
    try:
        return Vault.open(root)
    except VaultError as error:
        raise CommandError(str(error)) from error


def ask_new_passphrase(console: Console) -> str:
    console.say(
        "Choose a passphrase. Six or more random words is strong and easy to type;\n"
        "if you forget it, the journal cannot be recovered."
    )
    while True:
        first = console.secret("New passphrase: ")
        if len(first) < MIN_PASSPHRASE_LENGTH:
            console.say(f"Use at least {MIN_PASSPHRASE_LENGTH} characters.")
            continue
        if len(first) < RECOMMENDED_PASSPHRASE_LENGTH and not console.confirm(
            "That is short enough to be guessed by someone who copies your journal. Use it anyway?"
        ):
            continue
        if console.secret("Same passphrase again: ") == first:
            return first
        console.say("Those did not match. Try again.")


def unlock(vault: Vault, console: Console, use_keychain: bool = True) -> UnlockedVault:
    if use_keychain:
        seed = keychain.recall_seed(vault.fingerprint)
        if seed is not None:
            try:
                return vault.unlock_with_seed(seed)
            except crypto.WrongPassphrase:
                keychain.forget_seed(vault.fingerprint)
    for _ in range(UNLOCK_ATTEMPTS):
        try:
            return vault.unlock(console.secret("Passphrase: "))
        except crypto.WrongPassphrase:
            console.say("That passphrase does not open this journal.")
    raise CommandError("Not unlocked.")


def offer_to_remember(vault: UnlockedVault, console: Console) -> None:
    if keychain.available() and console.confirm(
        "Remember the key in this computer's keychain, so reading needs no passphrase?"
    ):
        if keychain.remember_seed(vault.fingerprint, vault.seed):
            console.say("Remembered. `journal forget-key` undoes this.")
        else:
            console.say("The keychain refused; you will be asked for the passphrase instead.")


# --- commands ---


def cmd_init(root: Path, console: Console) -> int:
    if Vault.exists(root):
        raise CommandError(f"A journal already exists at {root}.")
    vault = Vault.create(root, ask_new_passphrase(console))
    console.say(f"Created a journal at {root}.")
    offer_to_remember(vault, console)
    return 0


def cmd_import_legacy(root: Path, folders: list[Path], console: Console) -> int:
    """Bring entries from the first version of the app into this journal.

    Every imported entry is decrypted again and compared with the original before
    anything is reported as done, and originals are deleted only after that check.
    """
    for folder in folders:
        if not folder.is_dir():
            raise CommandError(f"{folder} is not a folder.")
    vault = unlock(open_vault(root), console)

    has_encrypted = any(path.suffix == ".json" for folder in folders for path in folder.iterdir())
    password = console.secret("Old journal password: ") if has_encrypted else None
    scan = scan_legacy(folders, password)
    if has_encrypted and not scan.entries and scan.failed:
        raise CommandError("The old password did not open any entry. Nothing was imported.")

    current = vault.load_all()
    if current.unreadable:
        raise CommandError(
            f"{len(current.unreadable)} entries in the journal cannot be read; "
            "fix that before importing (they are listed by `journal check`)."
        )
    already_there = {fingerprint(entry.created, entry.body) for entry in current.entries}
    to_import = [old for old in scan.entries if old.fingerprint not in already_there]

    imported = []
    for old in to_import:
        entry = Entry.new(body=old.body, at=old.created)
        vault.save(entry)
        imported.append((old, entry))

    mismatched = [
        old.source
        for old, entry in imported
        if (copy := vault.load(entry.id)).body != old.body or copy.created != old.created
    ]
    if mismatched:
        raise CommandError(
            "These entries did not read back correctly; the originals are untouched:\n"
            + "\n".join(f"  {path}" for path in mismatched)
        )

    skipped = len(scan.entries) - len(to_import)
    console.say(f"Imported {len(imported)} entries and checked each one.")
    if skipped:
        console.say(f"Skipped {count(skipped, 'entry', 'entries')} already in the journal.")
    if scan.duplicates:
        repeats = count(len(scan.duplicates), "file")
        console.say(f"Skipped {repeats} that repeated another old entry.")
    if scan.failed:
        console.say(f"Left alone {count(len(scan.failed), 'file')} that could not be read:")
        for path in scan.failed:
            console.say(f"  {path}")

    offer_to_delete_originals(scan.readable_files, console)
    return 0


def offer_to_delete_originals(paths: list[Path], console: Console) -> None:
    if not paths:
        return
    plaintext = [path for path in paths if path.suffix == ".txt"]
    console.say()
    console.say(
        f"The originals ({count(len(paths), 'file')}) are now in the new journal. The old "
        "encrypted files use a password that was published, so they are best deleted."
    )
    if plaintext:
        console.say(
            f"Unencrypted .txt files among them: {len(plaintext)}. Deleting a file on an SSD "
            "does not guarantee the data is gone, so full-disk encryption is the real protection."
        )
    if console.confirm(f"Delete the originals ({count(len(paths), 'file')}) now?"):
        for path in paths:
            path.unlink(missing_ok=True)
        console.say("Deleted.")
    else:
        console.say("Kept. They can be deleted by hand at any time.")


def cmd_change_passphrase(root: Path, console: Console) -> int:
    vault = unlock(open_vault(root), console, use_keychain=False)
    vault.change_passphrase(ask_new_passphrase(console))
    console.say("Changed. Other devices pick up the new passphrase when they next sync.")
    return 0


def cmd_forget_key(root: Path, console: Console) -> int:
    keychain.forget_seed(open_vault(root).fingerprint)
    console.say("This computer no longer remembers the key; reading will ask for the passphrase.")
    return 0


def cmd_check(root: Path, console: Console) -> int:
    """Decrypt every entry and report any that fail, without changing anything."""
    vault = unlock(open_vault(root), console)
    result = vault.load_all()
    console.say(f"{len(result.entries)} entries read correctly.")
    for path in result.unreadable:
        console.say(f"  cannot read {path}")
    return 1 if result.unreadable else 0


def cmd_sync_setup(
    root: Path, config: Config, repo: str, branch: str, console: Console, remote=None
) -> int:
    """Connect this device to a private GitHub repository and sync once.

    On a second computer, run this before `journal init`: the first sync brings the
    whole journal (still encrypted) down from GitHub.
    """
    if repo.count("/") != 1 or not all(repo.split("/")):
        raise CommandError("Give the repository as owner/name, e.g. ada/journal-vault.")
    console.say(
        "Sync needs a fine-grained GitHub token for this one repository, with\n"
        "Contents: read and write. Create one at github.com/settings/personal-access-tokens."
    )
    token = console.secret("Token: ").strip()
    remote = remote or GitHubRemote(repo, token, branch)
    try:
        remote.check_access()
    except SyncError as error:
        raise CommandError(str(error)) from error
    if keychain.store_token(repo, token):
        console.say("Token stored in this computer's keychain.")
    else:
        console.say(f"No keychain here: set {TOKEN_ENV} to the token in your shell instead.")
    save_config(Config(vault_path=config.vault_path, sync_repo=repo, sync_branch=branch))
    return run_sync(root, remote, console)


def cmd_sync(root: Path, config: Config, console: Console) -> int:
    try:
        remote = configured_remote(config)
    except SyncError as error:
        raise CommandError(str(error)) from error
    if remote is None:
        raise CommandError("Sync is not set up. Run: journal sync-setup owner/repository")
    return run_sync(root, remote, console)


def run_sync(root: Path, remote: GitHubRemote, console: Console) -> int:
    had_journal = Vault.exists(root)
    try:
        report = sync_vault(root, remote)
    except SyncError as error:
        raise CommandError(str(error)) from error
    console.say(f"Synced with {remote.repo}: {report.summary()}.")
    if not had_journal and Vault.exists(root):
        console.say(f"Your journal is now on this computer, at {root}.")
    for name in report.set_aside:
        console.say(f"Settings changed on two devices; this device's version is in {name}.")
    return 0


def cmd_pair_phone(
    root: Path, config: Config, out: Path, console: Console, client: httpx.Client | None = None
) -> int:
    """Write the file that turns the phone app into a capture device for this journal:
    the repository, a token, and the journal's public key (never the private key)."""
    vault = open_vault(root)
    if not config.sync_repo:
        raise CommandError("Set up sync first: journal sync-setup owner/repository")
    console.say(
        f"The phone sends entries to {config.sync_repo} with a GitHub token. Give it its\n"
        "own fine-grained token (this repository only, Contents: read and write), so you\n"
        "can revoke the phone's access alone if it is lost. Press Enter to reuse this\n"
        "computer's token instead."
    )
    token = console.secret("Token for the phone: ").strip() or github_token(config.sync_repo)
    if not token:
        raise CommandError("No token given, and none is stored on this computer.")
    try:
        GitHubRemote(config.sync_repo, token, config.sync_branch, client=client).check_access()
    except SyncError as error:
        raise CommandError(str(error)) from error

    pairing = Pairing(config.sync_repo, config.sync_branch, token, vault.public_key)
    write_atomic(out, pairing.to_json())
    out.chmod(0o600)
    console.say(
        f"Wrote {out}\n"
        f"Journal fingerprint: {pairing.fingerprint} (the phone shows it once paired)\n\n"
        "Copy it to the phone, then choose it in the app's pairing screen:\n"
        f"    adb push {out} /sdcard/Download/\n\n"
        "The file holds the token: delete it from both devices once the phone is paired."
    )
    return 0


def cmd_export(root: Path, folder: Path, console: Console) -> int:
    vault = unlock(open_vault(root), console)
    console.say(
        "The export is plain text: anyone who can open those files can read them.\n"
        f"It will be written to {folder}."
    )
    if not console.confirm("Export every entry as Markdown?"):
        return 1
    written = export_markdown(vault.load_all().entries, folder)
    console.say(f"Wrote {len(written)} files.")
    return 0


def cmd_backup(root: Path, folder: Path, console: Console) -> int:
    open_vault(root)
    archive = backup_zip(root, folder)
    console.say(f"Backed up to {archive}. It is still encrypted; unzip it to restore.")
    return 0


def cmd_stats(root: Path, console: Console, words: int) -> int:
    vault = unlock(open_vault(root), console)
    result = report(vault.load_all().entries, now_local())
    for line in stats_lines(result, words):
        console.say(line)
    return 0


def stats_lines(result: Report, words: int) -> list[str]:
    """A plain-text summary of the numbers view, for the terminal."""
    totals, streaks = result.totals, result.streaks
    if totals.entries == 0:
        return ["No entries yet, so nothing to count."]
    lines = [
        f"{count(totals.entries, 'entry', 'entries')}, {count(totals.words, 'word')}, "
        f"written on {count(totals.days_written, 'day')}",
        f"Streak: {count(streaks.current, 'day')} now, {streaks.longest:,} at most",
        f"Typical entry: {count(round(totals.median_words), 'word')} "
        f"(median; the mean is {totals.mean_words:,.0f})",
    ]
    top = result.top_words[:words]
    if top:
        width = max(len(stat.word) for stat in top)
        lines += ["", "Most used words"]
        lines += [f"  {stat.word:<{width}}  {stat.count:>7,}" for stat in top]
    vocab = result.vocabulary
    rows = [
        ("different words", f"{vocab.distinct:,}"),
        ("different per word written", f"{vocab.type_token_ratio:.3f}"),
        ("used only once", f"{vocab.hapax:,} ({vocab.hapax_share:.0%} of different words)"),
    ]
    if result.zipf is not None:
        rows.append(
            ("Zipf exponent s", f"{result.zipf.exponent:.2f} (R\u00b2 {result.zipf.r_squared:.3f})")
        )
    if result.heaps is not None:
        heaps = result.heaps
        rows.append(
            (
                "Heaps exponent b",
                f"{heaps.beta:.2f}, K {heaps.k:.1f} (R\u00b2 {heaps.r_squared:.3f})",
            )
        )
    width = max(len(name) for name, _ in rows)
    lines += ["", "Vocabulary"]
    lines += [f"  {name:<{width}}  {value}" for name, value in rows]
    return lines


def count(number: int, noun: str, plural: str | None = None) -> str:
    """1 day, 2 days, 1,204 words"""
    return f"{number:,} {noun if number == 1 else plural or noun + 's'}"


def cmd_remind(root: Path, console: Console, always: bool, today: date | None = None) -> int:
    """Show today's prompt as a desktop notification, unless something was already
    saved today. Meant to run from a daily timer (see contrib/systemd)."""
    vault = open_vault(root)
    today = today or date.today()
    if not always and saved_on(vault, today):
        console.say("Already written today; no reminder.")
        return 0
    prompt = prompt_for(today, load_prompts(root))
    if not send_notification("Time to write", prompt):
        console.say(f"Could not show a notification (is notify-send installed?)\n{prompt}")
        return 1
    return 0


def saved_on(vault: Vault, day: date) -> bool:
    """Whether any entry file was saved on `day`. File times need no key, so this works
    while the journal is locked. (An entry synced in that day counts too.)"""
    return any(
        datetime.fromtimestamp(path.stat().st_mtime).date() == day for path in vault.entry_paths()
    )


def send_notification(title: str, body: str) -> bool:
    command = shutil.which("notify-send")
    if command is None:
        return False
    result = subprocess.run(
        [command, "--app-name=Journal", title, body], check=False, capture_output=True
    )
    return result.returncode == 0


def cmd_where(root: Path, console: Console) -> int:
    console.say(f"journal     {root}")
    console.say(f"config      {config_path()}")
    console.say(f"your fonts  {user_fonts_dir()}")
    return 0


# --- entry point ---


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="journal", description="A private, minimal journal. Run with no command to write."
    )
    parser.add_argument("--vault", type=Path, help="use the journal in this folder")
    parser.add_argument(
        "--web", action="store_true", help="open the app in a browser tab instead of a window"
    )
    parser.add_argument(
        "--capture",
        action="store_true",
        help="open the phone's write-only capture mode, to try it on this computer",
    )
    commands = parser.add_subparsers(dest="command", metavar="command")
    commands.add_parser("init", help="create a new journal")
    importer = commands.add_parser(
        "import-legacy", help="import entries from the first version of the app"
    )
    importer.add_argument("folders", nargs="+", type=Path, help="folders of old entries")
    commands.add_parser("change-passphrase", help="choose a new passphrase")
    commands.add_parser("forget-key", help="stop remembering the key on this computer")
    commands.add_parser("check", help="decrypt every entry and report any that fail")
    setup = commands.add_parser("sync-setup", help="sync with a private GitHub repository")
    setup.add_argument("repo", help="owner/name of a private repository")
    setup.add_argument("--branch", default="main")
    commands.add_parser("sync", help="sync now")
    pair = commands.add_parser("pair-phone", help="make the file that pairs a phone")
    pair.add_argument(
        "--out", type=Path, default=Path("journal-pairing.json"), help="where to write it"
    )
    export = commands.add_parser("export", help="write every entry as a Markdown file")
    export.add_argument("folder", type=Path)
    backup = commands.add_parser("backup", help="zip the encrypted journal into a folder")
    backup.add_argument("folder", type=Path)
    stats = commands.add_parser("stats", help="print your numbers")
    stats.add_argument("--words", type=int, default=15, help="how many top words to list")
    remind = commands.add_parser(
        "remind", help="show today's prompt as a notification, unless you have written"
    )
    remind.add_argument("--always", action="store_true", help="remind even if you have written")
    commands.add_parser("where", help="show where the journal and settings are stored")
    return parser


def main(argv: Sequence[str] | None = None, console: Console | None = None) -> int:
    args = build_parser().parse_args(argv)
    console = console or Console()
    config = load_config()
    root = args.vault.expanduser() if args.vault else config.vault_root

    if args.command is None:
        from journal.ui.app import run  # Flet loads only when the window is wanted

        run(root, config, web=args.web, capture=args.capture)
        return 0

    handlers = {
        "init": lambda: cmd_init(root, console),
        "import-legacy": lambda: cmd_import_legacy(root, args.folders, console),
        "change-passphrase": lambda: cmd_change_passphrase(root, console),
        "forget-key": lambda: cmd_forget_key(root, console),
        "check": lambda: cmd_check(root, console),
        "sync-setup": lambda: cmd_sync_setup(root, config, args.repo, args.branch, console),
        "sync": lambda: cmd_sync(root, config, console),
        "pair-phone": lambda: cmd_pair_phone(root, config, args.out.expanduser(), console),
        "export": lambda: cmd_export(root, args.folder.expanduser(), console),
        "backup": lambda: cmd_backup(root, args.folder.expanduser(), console),
        "stats": lambda: cmd_stats(root, console, args.words),
        "remind": lambda: cmd_remind(root, console, args.always),
        "where": lambda: cmd_where(root, console),
    }
    try:
        return handlers[args.command]()
    except CommandError as error:
        console.say(str(error))
        return 1
    except (KeyboardInterrupt, EOFError):
        console.say()
        return 130


if __name__ == "__main__":
    sys.exit(main())
