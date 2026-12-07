"""Syncing the vault folder with a private GitHub repository. Only ciphertext leaves
the device: entries are already encrypted, and settings and prompts are not secret.

How a sync works:

1. Read the remote branch: its head commit and the git blob SHA of every file.
2. Compute the same SHAs for the local files (`sha1("blob <size>\\0" + bytes)`, so no
   git binary is needed) and load the base: what both sides held after the last sync.
3. Decide each file with a three-way comparison (`plan_sync`): a side that differs from
   the base has changed; if only one side changed, its version wins; if both changed,
   nothing is thrown away (see `plan_sync`).
4. Send every remote change as ONE commit (git blobs, a tree, a commit, then moving the
   branch). Moving the branch fails if another device pushed in the meantime, so a sync
   either lands completely or not at all; then it simply starts over.
5. Write downloads locally and record the new base in `.sync_state.json`.

Being offline just means the next sync has more to do: there is no queue to lose.
"""

from __future__ import annotations

import base64
import io
import json
import os
import tarfile
from dataclasses import dataclass, field
from pathlib import Path

import httpx

from journal import keychain
from journal.config import Config
from journal.files import blob_sha, write_atomic
from journal.vault import (
    ENTRIES_DIR,
    HEADER_FILE,
    VAULT_WRITE_LOCK,
    VaultHeader,
    conflict_copy_name,
)

STATE_FILE = ".sync_state.json"
SYNCED_FILES = (HEADER_FILE, "settings.json", "prompts.txt")
LOCAL_CONFLICT_SUFFIX = ".local-conflict"  # kept on this device only, never synced
README = (
    "This repository holds an encrypted journal written with minimalist-journal.\n"
    "Every entry is encrypted on the device that wrote it; nothing here is readable\n"
    "without the journal's passphrase.\n"
)
MAX_ATTEMPTS = 3

# Files per tree request when committing. Contents go inline in the tree requests: one
# request per file would pass GitHub's limit on writes per minute during a first sync.
TREE_BATCH_FILES = 200
# Above this many files to fetch, one tarball of the commit replaces a request per file.
TARBALL_FROM_FILES = 20
SLOW_DOWN = "GitHub asked this app to slow down. Sync will try again in a few minutes."


class SyncError(Exception):
    """Something to tell the person, in one sentence."""


class Offline(SyncError):
    """GitHub could not be reached. Nothing changed; try again later."""


class RemoteMoved(Exception):
    """Another device pushed between reading the branch and moving it."""


# --- what gets synced, and how files are compared ---


def is_entry_path(path: str) -> bool:
    folder, _, name = path.partition("/")
    return folder == ENTRIES_DIR and "/" not in name and name.endswith(".json")


def is_synced_path(path: str) -> bool:
    return path in SYNCED_FILES or is_entry_path(path)


def local_files(root: Path) -> dict[str, str]:
    files = {}
    for name in SYNCED_FILES:
        path = root / name
        if path.is_file():
            files[name] = blob_sha(path.read_bytes())
    entries = root / ENTRIES_DIR
    if entries.is_dir():
        for path in sorted(entries.glob("*.json")):
            files[f"{ENTRIES_DIR}/{path.name}"] = blob_sha(path.read_bytes())
    return files


def conflict_path(path: str, local_sha: str) -> str:
    """Where this device's version of an entry goes when both sides changed it.
    The vault later re-saves it as a separate entry with its own id."""
    folder, _, name = path.rpartition("/")
    return f"{folder}/{conflict_copy_name(name, local_sha)}"


# --- deciding (pure, so it can be tested exhaustively) ---


@dataclass
class SyncPlan:
    upload: list[str] = field(default_factory=list)
    download: list[str] = field(default_factory=list)
    delete_remote: list[str] = field(default_factory=list)
    delete_local: list[str] = field(default_factory=list)
    keep_both: list[str] = field(default_factory=list)  # entries changed on both sides
    keep_remote: list[str] = field(default_factory=list)  # other files changed on both sides

    @property
    def changes_remote(self) -> bool:
        return bool(self.upload or self.delete_remote or self.keep_both)


def plan_sync(
    local: dict[str, str | None], remote: dict[str, str | None], base: dict[str, str | None]
) -> SyncPlan:
    """Decide every file from its SHA here (L), there (R), and at the last sync (B).

    - L equals R: already in step.
    - Only one side differs from B: that side's version (or deletion) wins.
    - Both changed and one side deleted the file: the edit wins over the deletion.
    - Both edited an entry: both versions are kept as separate entries.
    - Both edited settings or prompts: GitHub's version wins, and this device's version
      is set aside next to it with a `.local-conflict` suffix.
    """
    plan = SyncPlan()
    for path in sorted(set(local) | set(remote) | set(base)):
        mine, theirs, before = local.get(path), remote.get(path), base.get(path)
        if mine == theirs:
            continue
        if mine == before:
            (plan.delete_local if theirs is None else plan.download).append(path)
        elif theirs == before:
            (plan.delete_remote if mine is None else plan.upload).append(path)
        elif mine is None:
            plan.download.append(path)
        elif theirs is None:
            plan.upload.append(path)
        elif is_entry_path(path):
            plan.keep_both.append(path)
        else:
            plan.keep_remote.append(path)
    return plan


# --- GitHub ---


@dataclass(frozen=True)
class Snapshot:
    head: str | None  # commit SHA, or None when the branch does not exist yet
    files: dict[str, str]  # synced paths only


class GitHubRemote:
    """The few GitHub REST calls sync needs. Works with a fine-grained personal access
    token limited to the one repository, with Contents: read and write."""

    API = "https://api.github.com"

    def __init__(
        self, repo: str, token: str, branch: str = "main", client: httpx.Client | None = None
    ):
        self.repo = repo
        self.branch = branch
        self.client = client or httpx.Client(timeout=30)
        self.headers = {
            "Authorization": f"Bearer {token}",
            "Accept": "application/vnd.github+json",
            "X-GitHub-Api-Version": "2022-11-28",
            "User-Agent": "minimalist-journal",
        }

    # --- HTTP plumbing ---

    def _request(self, method: str, path: str, **kwargs) -> httpx.Response:
        url = f"{self.API}/repos/{self.repo}{path}"
        try:
            response = self.client.request(method, url, headers=self.headers, **kwargs)
        except httpx.TransportError as error:
            raise Offline("GitHub cannot be reached right now.") from error
        if response.status_code == 401:
            raise SyncError("GitHub refused the token. It may have expired: journal sync-setup.")
        if response.status_code == 429 or (
            response.status_code == 403 and _is_rate_limit(response)
        ):
            raise SyncError(SLOW_DOWN)
        if response.status_code == 403:
            raise SyncError("The token cannot write to this repository (it needs Contents: write).")
        return response

    def _json(self, method: str, path: str, ok=(200, 201), **kwargs) -> dict:
        response = self._request(method, path, **kwargs)
        if response.status_code not in ok:
            raise SyncError(f"GitHub answered {response.status_code} to {method} {path}.")
        return response.json()

    # --- reading ---

    def check_access(self) -> None:
        """Refuse a repository that is missing, public, or read-only."""
        response = self._request("GET", "")
        if response.status_code == 404:
            raise SyncError(f"{self.repo} was not found, or the token cannot see it.")
        info = response.json()
        if not info.get("private"):
            raise SyncError(f"{self.repo} is public. Sync only uses private repositories.")
        if not info.get("permissions", {}).get("push", False):
            raise SyncError("The token can read this repository but not write to it.")

    def snapshot(self) -> Snapshot:
        response = self._request("GET", f"/git/ref/heads/{self.branch}")
        if response.status_code == 409:  # an empty repository: no commits at all
            self._initialize()
            response = self._request("GET", f"/git/ref/heads/{self.branch}")
        if response.status_code == 404:
            return Snapshot(head=None, files={})
        if response.status_code != 200:
            raise SyncError(f"GitHub answered {response.status_code} when reading the branch.")
        head = response.json()["object"]["sha"]
        tree_sha = self._json("GET", f"/git/commits/{head}")["tree"]["sha"]
        files = {
            path: sha for path, sha in self._list_tree(tree_sha).items() if is_synced_path(path)
        }
        return Snapshot(head=head, files=files)

    def _list_tree(self, tree_sha: str) -> dict[str, str]:
        """Every file in a tree, path -> blob SHA."""
        tree = self._json("GET", f"/git/trees/{tree_sha}", params={"recursive": "1"})
        if tree.get("truncated"):
            raise SyncError("The repository is too large for GitHub to list in one request.")
        return {item["path"]: item["sha"] for item in tree["tree"] if item["type"] == "blob"}

    def blob(self, sha: str) -> bytes:
        record = self._json("GET", f"/git/blobs/{sha}")
        data = base64.b64decode(record["content"])
        if blob_sha(data) != sha:
            raise SyncError("A file from GitHub did not match its checksum; try again.")
        return data

    def download(self, commit: str, wanted: dict[str, str]) -> dict[str, bytes]:
        """The bytes of each wanted file (path -> blob SHA) as of `commit`.

        Many files come in one tarball of the commit; a few, or any the tarball lacked,
        come one request each. Every file is checked against its blob SHA either way.
        """
        found: dict[str, bytes] = {}
        if len(wanted) > TARBALL_FROM_FILES:
            found = self._from_tarball(commit, wanted)
        for path, sha in wanted.items():
            if path not in found:
                found[path] = self.blob(sha)
        return found

    def _from_tarball(self, commit: str, wanted: dict[str, str]) -> dict[str, bytes]:
        """Wanted files read from the commit's tarball, in memory (nothing is extracted
        to disk). GitHub redirects the request to its download host; httpx leaves the
        token behind on that redirect, and the link it redirects to needs none."""
        response = self._request("GET", f"/tarball/{commit}", follow_redirects=True)
        if response.status_code != 200:
            return {}  # the caller fetches the files one by one instead
        found: dict[str, bytes] = {}
        with tarfile.open(fileobj=io.BytesIO(response.content), mode="r:gz") as archive:
            for member in archive:
                # Every path starts with one folder named after the repository and commit.
                _, _, path = member.name.partition("/")
                sha = wanted.get(path)
                if sha is None or not member.isfile():
                    continue
                data = archive.extractfile(member).read()
                if blob_sha(data) == sha:
                    found[path] = data
        return found

    # --- writing ---

    def _initialize(self) -> None:
        """Git's data API does not work on an empty repository, so the first commit (a
        README saying what the repository is) goes through the contents API."""
        self._json(
            "PUT",
            "/contents/README.md",
            json={
                "message": "Start the journal",
                "content": base64.b64encode(README.encode()).decode(),
                "branch": self.branch,
            },
        )

    def create_blob(self, data: bytes) -> str:
        payload = {"content": base64.b64encode(data).decode(), "encoding": "base64"}
        return self._json("POST", "/git/blobs", json=payload)["sha"]

    def _tree_item(self, path: str, data: bytes | None) -> dict:
        item: dict = {"path": path, "mode": "100644", "type": "blob"}
        if data is None:
            item["sha"] = None  # deletes the path
        elif (text := _as_text(data)) is not None:
            item["content"] = text
        else:  # not text (none of the journal's files should be): its own request
            item["sha"] = self.create_blob(data)
        return item

    def _check_tree(self, tree: str, changes: dict[str, bytes | None]) -> None:
        stored = self._list_tree(tree)
        for path, data in changes.items():
            expected = None if data is None else blob_sha(data)
            if stored.get(path) != expected:
                raise SyncError(f"GitHub stored {path} differently than it was sent.")

    def commit(self, parent: str | None, changes: dict[str, bytes | None], message: str) -> str:
        """One commit that writes each path's bytes, or deletes it (None).

        Contents go inline in the tree requests, `TREE_BATCH_FILES` files per request,
        each batch building on the tree the last one made. Before the branch moves, the
        finished tree is listed and checked file by file, so what was recorded as sent
        is exactly what GitHub holds.
        """
        items = [self._tree_item(path, data) for path, data in sorted(changes.items())]
        tree = self._json("GET", f"/git/commits/{parent}")["tree"]["sha"] if parent else None
        for start in range(0, len(items), TREE_BATCH_FILES):
            request: dict = {"tree": items[start : start + TREE_BATCH_FILES]}
            if tree is not None:
                request["base_tree"] = tree
            tree = self._json("POST", "/git/trees", json=request)["sha"]
        self._check_tree(tree, changes)

        parents = [parent] if parent else []
        payload = {"message": message, "tree": tree, "parents": parents}
        commit = self._json("POST", "/git/commits", json=payload)["sha"]
        if parent is None:
            ref = {"ref": f"refs/heads/{self.branch}", "sha": commit}
            self._json("POST", "/git/refs", json=ref)
            return commit
        response = self._request(
            "PATCH", f"/git/refs/heads/{self.branch}", json={"sha": commit, "force": False}
        )
        if response.status_code == 422:
            raise RemoteMoved
        if response.status_code != 200:
            raise SyncError(f"GitHub answered {response.status_code} when moving the branch.")
        return commit


def _is_rate_limit(response: httpx.Response) -> bool:
    """A 403 can mean a missing permission or a rate limit; GitHub says which."""
    if response.headers.get("x-ratelimit-remaining") == "0":
        return True
    try:
        body = response.json()
    except ValueError:
        return False
    message = body.get("message", "") if isinstance(body, dict) else ""
    return "rate limit" in str(message).lower()


def _as_text(data: bytes) -> str | None:
    """The file as text, if it can travel as text and arrive as the same bytes."""
    if b"\0" in data:
        return None
    try:
        return data.decode("utf-8")
    except UnicodeDecodeError:
        return None


# --- the base: what both sides held after the last sync ---


@dataclass(frozen=True)
class SyncState:
    commit: str | None = None
    files: dict[str, str] = field(default_factory=dict)


def load_state(root: Path) -> SyncState:
    try:
        record = json.loads((root / STATE_FILE).read_text())
        return SyncState(commit=record.get("commit"), files=dict(record.get("files", {})))
    except (FileNotFoundError, json.JSONDecodeError):
        return SyncState()


def save_state(root: Path, state: SyncState) -> None:
    record = {"commit": state.commit, "files": state.files}
    write_atomic(root / STATE_FILE, json.dumps(record, indent=1).encode())


# --- syncing ---


@dataclass
class SyncReport:
    uploaded: int = 0
    downloaded: list[str] = field(default_factory=list)
    deleted_here: int = 0
    deleted_there: int = 0
    kept_both: int = 0
    set_aside: list[str] = field(default_factory=list)  # local copies of settings/prompts

    @property
    def changed_entries_here(self) -> bool:
        return any(is_entry_path(path) for path in self.downloaded) or bool(self.kept_both)

    def summary(self) -> str:
        parts = []
        if self.uploaded or self.deleted_there:
            parts.append(f"sent {self.uploaded + self.deleted_there}")
        if self.downloaded or self.deleted_here:
            parts.append(f"received {len(self.downloaded) + self.deleted_here}")
        if self.kept_both:
            parts.append(f"{self.kept_both} edited on two devices, both versions kept")
        return ", ".join(parts) if parts else "already up to date"


def sync_vault(root: Path, remote: GitHubRemote, device: str = "desktop") -> SyncReport:
    """Bring `root` and the remote branch into step. Retries if another device pushes
    at the same moment."""
    for _ in range(MAX_ATTEMPTS):
        try:
            return _sync_once(root, remote, device)
        except RemoteMoved:
            continue
    raise SyncError("Another device kept syncing at the same moment; try again shortly.")


def _sync_once(root: Path, remote: GitHubRemote, device: str) -> SyncReport:
    snapshot = remote.snapshot()
    state = load_state(root)
    local = local_files(root)
    _refuse_a_different_journal(root, remote, local, snapshot)

    plan = plan_sync(local, snapshot.files, state.files)
    report = SyncReport()

    # Remote side first, as one commit. Nothing local has changed if this fails.
    changes: dict[str, bytes | None] = {}
    for path in plan.upload:
        changes[path] = (root / path).read_bytes()
        report.uploaded += 1
    for path in plan.delete_remote:
        changes[path] = None
        report.deleted_there += 1
    for path in plan.keep_both:
        changes[conflict_path(path, local[path])] = (root / path).read_bytes()
        report.kept_both += 1
    head = snapshot.head
    if changes:
        head = remote.commit(head, changes, f"Sync from {device}")
    sent = {path: None if data is None else blob_sha(data) for path, data in changes.items()}
    agreed = {**snapshot.files, **sent}

    # Fetch everything to write here before taking the vault's write lock, so the lock
    # is never held across a network request (an autosave would wait on it).
    fetch = plan.download + plan.keep_both + plan.keep_remote
    incoming = {}
    if fetch:
        assert snapshot.head is not None  # files to fetch means the branch has commits
        incoming = remote.download(snapshot.head, {path: snapshot.files[path] for path in fetch})

    # Then the local side, holding the lock so an autosave cannot land between checking
    # a file and replacing it.
    with VAULT_WRITE_LOCK:
        for path in plan.keep_both:
            write_atomic(root / conflict_path(path, local[path]), (root / path).read_bytes())
            _write_if_unchanged(root, path, local[path], incoming[path])
            report.downloaded.append(path)
        for path in plan.keep_remote:
            aside = root / (path + LOCAL_CONFLICT_SUFFIX)
            write_atomic(aside, (root / path).read_bytes())
            report.set_aside.append(aside.name)
            _write_if_unchanged(root, path, local[path], incoming[path])
            report.downloaded.append(path)
        for path in plan.download:
            if _write_if_unchanged(root, path, local.get(path), incoming[path]):
                report.downloaded.append(path)
        for path in plan.delete_local:
            target = root / path
            if target.exists() and blob_sha(target.read_bytes()) == local[path]:
                target.unlink()
                report.deleted_here += 1

    files = {path: sha for path, sha in agreed.items() if sha is not None}
    save_state(root, SyncState(commit=head, files=files))
    return report


def _write_if_unchanged(root: Path, path: str, expected: str | None, data: bytes) -> bool:
    """Replace a local file only if it still holds what the plan saw. If it was edited
    since, the edit is kept and the next sync sends it."""
    target = root / path
    current = blob_sha(target.read_bytes()) if target.exists() else None
    if current != expected:
        return False
    write_atomic(target, data)
    return True


def _refuse_a_different_journal(
    root: Path, remote: GitHubRemote, local: dict[str, str], snapshot: Snapshot
) -> None:
    """Two journals must never be mixed in one repository: compare public keys."""
    theirs = snapshot.files.get(HEADER_FILE)
    if HEADER_FILE not in local or theirs is None or local[HEADER_FILE] == theirs:
        return
    mine = VaultHeader.from_json((root / HEADER_FILE).read_bytes())
    other = VaultHeader.from_json(remote.blob(theirs))
    if mine.public_key != other.public_key:
        raise SyncError(
            f"{remote.repo} holds a different journal. Nothing was changed on either side."
        )


# --- configuration helpers used by the CLI and the app ---

TOKEN_ENV = "JOURNAL_GITHUB_TOKEN"


def github_token(repo: str) -> str | None:
    """The sync token: from the keychain, or from an environment variable on a machine
    without one."""
    return os.environ.get(TOKEN_ENV) or keychain.load_token(repo)


def configured_remote(config: Config) -> GitHubRemote | None:
    """The remote this device syncs with, or None when sync is not set up."""
    if not config.sync_repo:
        return None
    token = github_token(config.sync_repo)
    if not token:
        raise SyncError("No GitHub token is stored for sync. Set one with: journal sync-setup")
    return GitHubRemote(config.sync_repo, token, config.sync_branch)


def sync_configured(root: Path, config: Config) -> SyncReport:
    """Sync with this device's configured remote: the whole job, including reading the
    token, which can wait on the keychain. The app runs this off the UI thread."""
    remote = configured_remote(config)
    if remote is None:
        raise SyncError("Sync is not set up. Run: journal sync-setup owner/repository")
    return sync_vault(root, remote)
