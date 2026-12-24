import datetime as dt
import json
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

import pytest
from cryptography.hazmat.primitives.asymmetric import ec

from tests.test_history import append_status
from tests.test_jades import make_signer_cert
from tests.test_trustlist import NOW, repo  # noqa: F401  (fixture)
from trustlist.model import load_config
from trustlist.publish import Bucket, PublishError, publish
from trustlist.verify import verify_list

KEY = ec.generate_private_key(ec.SECP384R1())
CERT = make_signer_cert(KEY, not_before=NOW - dt.timedelta(days=1))


@pytest.fixture
def storage():
    """Cloud Storage, as far as publishing uses it. Lists two at a time."""
    objects: dict[str, bytes] = {}
    fail_on: set[str] = set()

    class Handler(BaseHTTPRequestHandler):
        def answer(self, status, body=b""):
            self.send_response(status)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def do_GET(self):
            assert self.headers["Authorization"] == "Bearer t"
            url = urlparse(self.path)
            if url.path == "/storage/v1/b/b/o":
                q = parse_qs(url.query)
                prefix, start = q["prefix"][0], int(q.get("pageToken", ["0"])[0])
                dirs = sorted({prefix + n[len(prefix):].split("/")[0] + "/" for n in objects if n.startswith(prefix)})
                page = {"prefixes": dirs[start:start + 2]}
                if start + 2 < len(dirs):
                    page["nextPageToken"] = str(start + 2)
                return self.answer(200, json.dumps(page).encode())
            data = objects.get(url.path.removeprefix("/b/"))
            self.answer(404) if data is None else self.answer(200, data)

        def do_PUT(self):
            name, data = self.path.removeprefix("/b/"), self.rfile.read(int(self.headers["Content-Length"]))
            if name in fail_on:
                return self.answer(500)
            if self.headers["x-goog-if-generation-match"] == "0" and name in objects:
                return self.answer(412)
            objects[name] = data
            self.answer(200)

        def log_message(self, *_):
            pass

    server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    bucket = Bucket("b", "t", f"http://127.0.0.1:{server.server_port}")
    bucket.objects, bucket.fail_on = objects, fail_on
    yield bucket
    server.shutdown()


def test_publishes_every_list_twice(repo, storage, tmp_path):  # noqa: F811
    assert publish(storage, CERT, KEY, NOW, repo) == 1
    names = {n.removeprefix("v1/latest/") for n in storage.objects if n.startswith("v1/latest/")}
    assert len(names) == 10 and "list-signer.pem" in names  # three lists of three files, and the signer
    for name in names:
        assert storage.objects[f"v1/seq/1/{name}"] == storage.objects[f"v1/latest/{name}"]
        (tmp_path / name).write_bytes(storage.objects[f"v1/latest/{name}"])
    for cfg in load_config(repo)["lists"].values():
        assert "OK (seq 1" in verify_list(str(tmp_path), cfg, CERT, NOW)


def test_numbers_go_up_and_old_versions_stay(repo, storage):  # noqa: F811
    for n in range(1, 13):  # past a page of the listing, and past 9, which sorts after 10 as text
        assert publish(storage, CERT, KEY, NOW, repo) == n
    first = {n: d for n, d in storage.objects.items() if n.startswith("v1/seq/1/")}
    publish(storage, CERT, KEY, NOW, repo)
    assert first.items() <= storage.objects.items()


def test_a_half_finished_upload_uses_up_its_number(repo, storage):  # noqa: F811
    publish(storage, CERT, KEY, NOW, repo)
    latest = {n: d for n, d in storage.objects.items() if "/latest/" in n}
    storage.fail_on.add("v1/seq/2/list-signer.pem")
    with pytest.raises(OSError):
        publish(storage, CERT, KEY, NOW, repo)
    assert latest.items() <= storage.objects.items()  # still the first
    assert publish(storage, CERT, KEY, NOW, repo) == 3


def test_recovers_from_stopping_inside_latest(repo, storage):  # noqa: F811
    publish(storage, CERT, KEY, NOW, repo)
    storage.fail_on.add("v1/latest/C2PA-TRUST-LIST.json")  # the new .jws is there already
    with pytest.raises(OSError):
        publish(storage, CERT, KEY, NOW, repo)
    storage.fail_on.clear()
    assert publish(storage, CERT, KEY, NOW, repo) == 3


def test_an_existing_version_is_never_overwritten(storage):
    storage.put("v1/seq/1/a.pem", b"1", "", new=True)
    with pytest.raises(PublishError, match="already exists"):
        storage.put("v1/seq/1/a.pem", b"2", "", new=True)
    assert storage.objects["v1/seq/1/a.pem"] == b"1"


def test_rewritten_history_is_refused(repo, storage):  # noqa: F811
    append_status(repo, "tsa", "a", "untrusted", "2026-02-01T00:00:00Z")
    publish(storage, CERT, KEY, NOW, repo)
    before = dict(storage.objects)
    path = repo / "entries/tsa/a.yaml"
    path.write_text(path.read_text().replace("2026-02-01", "2026-03-01"))
    with pytest.raises(PublishError, match="not valid"):
        publish(storage, CERT, KEY, NOW, repo)
    assert storage.objects == before


def test_a_damaged_latest_is_refused(repo, storage):  # noqa: F811
    """Taking it for a new list would skip the check on its history."""
    publish(storage, CERT, KEY, NOW, repo)
    del storage.objects["v1/latest/C2PA-TRUST-LIST.jws"]
    with pytest.raises(PublishError, match="jws is missing"):
        publish(storage, CERT, KEY, NOW, repo)


def test_another_signers_list_is_refused(repo, storage):  # noqa: F811
    publish(storage, CERT, KEY, NOW, repo)
    other = ec.generate_private_key(ec.SECP384R1())
    with pytest.raises(PublishError, match="not valid"):
        publish(storage, make_signer_cert(other, not_before=NOW - dt.timedelta(days=1)), other, NOW, repo)
