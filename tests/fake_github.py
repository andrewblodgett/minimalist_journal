"""An in-memory stand-in for the parts of GitHub's REST API that sync uses.

It keeps real git semantics where they matter: blob SHAs are computed the way git does,
commits form a chain, and moving a branch to a commit that does not descend from its
current head is refused with 422, as GitHub does. Tarballs are served the way GitHub
serves them: a redirect to a separate download host, whose link needs no token.
"""

from __future__ import annotations

import base64
import hashlib
import io
import json
import re
import tarfile
from collections.abc import Callable

import httpx

from journal.sync import blob_sha

DOWNLOAD_HOST = "codeload.github.com"


class FakeGitHub:
    def __init__(self, repo: str = "me/journal-vault", private: bool = True):
        self.repo = repo
        self.private = private
        self.token = "test-token"
        self.blobs: dict[str, bytes] = {}
        self.trees: dict[str, dict[str, str]] = {}  # tree sha -> {path: blob sha}
        self.commits: dict[str, tuple[str, list[str]]] = {}  # sha -> (tree, parents)
        self.refs: dict[str, str] = {}  # branch -> commit sha
        self.offline = False
        self.rate_limited = False  # answer every request with a secondary-limit 403
        self.before_ref_update: Callable[[], None] | None = None  # to simulate a race
        self.tampered_in_tarball: set[str] = set()  # paths whose tarball copy is altered
        self.alter_inline_content = False  # store tree contents other than what was sent
        self.requests: list[str] = []
        self.token_sent_to_download_host = False

    # --- helpers for tests ---

    def client(self) -> httpx.Client:
        return httpx.Client(transport=httpx.MockTransport(self.handle))

    def files(self, branch: str = "main") -> dict[str, bytes]:
        if branch not in self.refs:
            return {}
        tree, _ = self.commits[self.refs[branch]]
        return {path: self.blobs[sha] for path, sha in self.trees[tree].items()}

    def writes(self) -> list[str]:
        """The requests that created or changed something, which GitHub rate-limits."""
        return [request for request in self.requests if not request.startswith("GET ")]

    def commit_count(self, branch: str = "main") -> int:
        count, sha = 0, self.refs.get(branch)
        while sha:
            count += 1
            parents = self.commits[sha][1]
            sha = parents[0] if parents else None
        return count

    def push_directly(self, path: str, data: bytes, branch: str = "main") -> None:
        """Another device's commit, made behind the test's back."""
        sha = self._store_blob(data)
        head = self.refs[branch]
        tree = dict(self.trees[self.commits[head][0]])
        tree[path] = sha
        self.refs[branch] = self._store_commit(self._store_tree(tree), [head])

    # --- storage ---

    def _store_blob(self, data: bytes) -> str:
        sha = blob_sha(data)
        self.blobs[sha] = data
        return sha

    def _store_tree(self, tree: dict[str, str]) -> str:
        sha = hashlib.sha1(json.dumps(sorted(tree.items())).encode()).hexdigest()
        self.trees[sha] = tree
        return sha

    def _store_commit(self, tree: str, parents: list[str]) -> str:
        sha = hashlib.sha1(f"{tree}{parents}{len(self.commits)}".encode()).hexdigest()
        self.commits[sha] = (tree, parents)
        return sha

    def _descends_from(self, commit: str, ancestor: str) -> bool:
        pending = [commit]
        while pending:
            sha = pending.pop()
            if sha == ancestor:
                return True
            pending.extend(self.commits[sha][1])
        return False

    def _tarball(self, commit: str) -> bytes:
        folder = f"{self.repo.replace('/', '-')}-{commit[:7]}"
        buffer = io.BytesIO()
        with tarfile.open(fileobj=buffer, mode="w:gz") as archive:
            for path, sha in sorted(self.trees[self.commits[commit][0]].items()):
                data = self.blobs[sha]
                if path in self.tampered_in_tarball:
                    data = data + b" "
                member = tarfile.TarInfo(f"{folder}/{path}")
                member.size = len(data)
                archive.addfile(member, io.BytesIO(data))
        return buffer.getvalue()

    # --- the API ---

    def handle(self, request: httpx.Request) -> httpx.Response:
        if self.offline:
            raise httpx.ConnectError("offline", request=request)
        if request.url.host == DOWNLOAD_HOST:
            self.requests.append(f"GET {DOWNLOAD_HOST}")
            self.token_sent_to_download_host |= "Authorization" in request.headers
            commit = request.url.path.rsplit("/", 1)[-1]
            return httpx.Response(200, content=self._tarball(commit))
        if self.rate_limited:
            message = "You have exceeded a secondary rate limit. Please wait a few minutes."
            return httpx.Response(403, json={"message": message})
        if request.headers.get("Authorization") != f"Bearer {self.token}":
            return httpx.Response(401, json={"message": "Bad credentials"})
        prefix = f"/repos/{self.repo}"
        path = request.url.path
        if not path.startswith(prefix):
            return httpx.Response(404, json={"message": "Not Found"})
        route = path[len(prefix) :]
        self.requests.append(f"{request.method} {route}")
        body = json.loads(request.content) if request.content else {}
        method = request.method

        if method == "GET" and route == "":
            return httpx.Response(
                200, json={"private": self.private, "permissions": {"push": True}}
            )

        if match := re.fullmatch(r"/git/ref/heads/(.+)", route):
            if not self.commits:
                return httpx.Response(409, json={"message": "Git Repository is empty."})
            branch = match.group(1)
            if branch not in self.refs:
                return httpx.Response(404, json={"message": "Not Found"})
            return httpx.Response(200, json={"object": {"sha": self.refs[branch]}})

        if match := re.fullmatch(r"/git/commits/(\w+)", route):
            tree, parents = self.commits[match.group(1)]
            return httpx.Response(200, json={"tree": {"sha": tree}, "parents": parents})

        if match := re.fullmatch(r"/git/trees/(\w+)", route):
            items = [
                {"path": p, "type": "blob", "sha": s, "mode": "100644"}
                for p, s in self.trees[match.group(1)].items()
            ]
            return httpx.Response(200, json={"tree": items, "truncated": False})

        if match := re.fullmatch(r"/tarball/(\w+)", route):
            link = f"https://{DOWNLOAD_HOST}/{self.repo}/legacy.tar.gz/{match.group(1)}"
            return httpx.Response(302, headers={"Location": link})

        if match := re.fullmatch(r"/git/blobs/(\w+)", route):
            content = base64.b64encode(self.blobs[match.group(1)]).decode()
            return httpx.Response(200, json={"content": content, "encoding": "base64"})

        if method == "POST" and route == "/git/blobs":
            if not self.commits:
                return httpx.Response(409, json={"message": "Git Repository is empty."})
            sha = self._store_blob(base64.b64decode(body["content"]))
            return httpx.Response(201, json={"sha": sha})

        if method == "POST" and route == "/git/trees":
            tree = dict(self.trees[body["base_tree"]]) if "base_tree" in body else {}
            for item in body["tree"]:
                if "content" in item:
                    content = item["content"] + (" " if self.alter_inline_content else "")
                    tree[item["path"]] = self._store_blob(content.encode("utf-8"))
                elif item["sha"] is None:
                    tree.pop(item["path"], None)
                else:
                    tree[item["path"]] = item["sha"]
            return httpx.Response(201, json={"sha": self._store_tree(tree)})

        if method == "POST" and route == "/git/commits":
            sha = self._store_commit(body["tree"], body["parents"])
            return httpx.Response(201, json={"sha": sha})

        if method == "POST" and route == "/git/refs":
            self.refs[body["ref"].removeprefix("refs/heads/")] = body["sha"]
            return httpx.Response(201, json={})

        if match := re.fullmatch(r"/git/refs/heads/(.+)", route):
            if self.before_ref_update:
                hook, self.before_ref_update = self.before_ref_update, None
                hook()
            branch = match.group(1)
            if not self._descends_from(body["sha"], self.refs[branch]):
                return httpx.Response(422, json={"message": "Update is not a fast forward"})
            self.refs[branch] = body["sha"]
            return httpx.Response(200, json={})

        if method == "PUT" and (match := re.fullmatch(r"/contents/(.+)", route)):
            sha = self._store_blob(base64.b64decode(body["content"]))
            branch = body.get("branch", "main")
            parent = self.refs.get(branch)
            tree = dict(self.trees[self.commits[parent][0]]) if parent else {}
            tree[match.group(1)] = sha
            self.refs[branch] = self._store_commit(
                self._store_tree(tree), [parent] if parent else []
            )
            return httpx.Response(201, json={"content": {"sha": sha}})

        return httpx.Response(404, json={"message": f"no fake for {method} {route}"})
