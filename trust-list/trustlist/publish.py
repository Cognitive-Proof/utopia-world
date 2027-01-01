"""Build, check, sign and upload the lists, from this computer.

  python -m trustlist.publish --dry-run   everything but the upload; doesn't contact Google Cloud
  python -m trustlist.publish             the same, then uploads to the bucket

Signs with pki/private/trust-list/signer.key, and uploads as whoever `gcloud` is signed in as. Each publish gets the
next sequence number and its own v1/seq/<N>/, which is never overwritten; then v1/latest/ is replaced. If an upload
stops half-way, run it again: it takes the next number.
"""

from __future__ import annotations

import argparse
import datetime as dt
import json
import re
import subprocess
import sys
import tempfile
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

from cryptography import x509
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import ec

from . import jades
from .build import build_all
from .keys import load_ec_key
from .model import PKI, ROOT, SIGNER_CERT, SIGNER_KEY, all_lists, load_config
from .sign import sign_dist
from .validate import Report, validate_dist, validate_history, validate_sources
from .verify import tls_context, verify_list

BUCKET = "utopia-world-trust-list"  # deploy/trust-list/deploy.sh makes it
PREFIX = "v1"
SIGNER_NAME = "list-signer.pem"
CONTENT_TYPES = {".json": "application/json", ".jws": "application/jose", ".pem": "application/x-pem-file"}


class PublishError(Exception):
    pass


class Bucket:
    """The little of Cloud Storage this needs."""

    def __init__(self, name: str, token: str, url: str = "https://storage.googleapis.com") -> None:
        self.name, self.token, self.url = name, token, url

    def _request(self, method: str, path: str, data: bytes | None = None, headers: dict | None = None) -> bytes:
        req = urllib.request.Request(
            f"{self.url}/{path}", data=data, method=method, headers={"Authorization": f"Bearer {self.token}", **(headers or {})}
        )
        context = tls_context() if self.url.startswith("https:") else None
        with urllib.request.urlopen(req, timeout=60, context=context) as resp:
            return resp.read()

    def sequences(self) -> set[int]:
        """Every N with at least one object under seq/N/, so a half-finished upload's number isn't used again."""
        used, token = set(), None
        while True:
            query = {"prefix": f"{PREFIX}/seq/", "delimiter": "/", "fields": "prefixes,nextPageToken"}
            if token:
                query["pageToken"] = token
            page = json.loads(self._request("GET", f"storage/v1/b/{self.name}/o?{urllib.parse.urlencode(query)}"))
            for p in page.get("prefixes", []):
                if m := re.fullmatch(rf"{PREFIX}/seq/(\d+)/", p):
                    used.add(int(m.group(1)))
            token = page.get("nextPageToken")
            if not token:
                return used

    def get(self, name: str) -> bytes | None:
        try:
            return self._request("GET", f"{self.name}/{name}")
        except urllib.error.HTTPError as exc:
            if exc.code == 404:
                return None
            raise

    def put(self, name: str, data: bytes, cache_control: str, new: bool) -> None:
        headers = {"Content-Type": CONTENT_TYPES[Path(name).suffix], "Cache-Control": cache_control}
        if new:
            headers["x-goog-if-generation-match"] = "0"  # refused if it exists
        try:
            self._request("PUT", f"{self.name}/{name}", data, headers)
        except urllib.error.HTTPError as exc:
            if exc.code == 412:
                raise PublishError(f"{name} already exists; is someone else publishing? Run it again") from exc
            raise


def sequence_of(list_json: bytes) -> int:
    payload = json.loads(list_json)
    if "LoTE" in payload:
        return int(payload["LoTE"]["ListAndSchemeInformation"]["LoTESequenceNumber"])
    return int(payload["sequence"])


def prepare(
    dist: Path, sequence: int, cert: x509.Certificate, key: ec.EllipticCurvePrivateKey, now: dt.datetime,
    previous: Path | None = None, root: Path = ROOT,
) -> list[str]:
    """Build, validate, sign and verify into `dist`. Returns a line about each list."""
    build_all(dist, sequence, now, root)
    report = Report()
    validate_sources(report, now, root)
    validate_dist(report, dist, root)
    if previous:
        validate_history(report, dist, str(previous), cert, now, root)
    report.print()
    if report.errors:
        raise PublishError("the lists are not valid; nothing was signed")
    sign_dist(dist, cert, jades.LocalSigner(key), now, root)
    (dist / SIGNER_NAME).write_bytes(cert.public_bytes(serialization.Encoding.PEM))
    return [verify_list(str(dist), cfg, cert, now) for cfg in all_lists(load_config(root))]


def publish(
    bucket: Bucket, cert: x509.Certificate, key: ec.EllipticCurvePrivateKey, now: dt.datetime, root: Path = ROOT
) -> int:
    """Returns the sequence number published."""
    names = [cfg["basename"] for cfg in all_lists(load_config(root))]
    with tempfile.TemporaryDirectory() as tmp:
        dist, previous = Path(tmp) / "dist", Path(tmp) / "previous"
        previous.mkdir()
        used = bucket.sequences()
        for name in names:
            jws = bucket.get(f"{PREFIX}/latest/{name}.jws")
            if jws is None:
                # A new list has neither file. Otherwise its history can't be checked, so don't take it for a new one.
                if bucket.get(f"{PREFIX}/latest/{name}.json") is not None:
                    raise PublishError(f"{PREFIX}/latest/{name}.jws is missing; restore it from {PREFIX}/seq/ first")
                continue
            # Only the signed copy counts: after an upload that stopped half-way, the .json may be an older one.
            payload = jades.b64url_decode(jws.decode("ascii").split(".")[1])
            (previous / f"{name}.jws").write_bytes(jws)
            (previous / f"{name}.json").write_bytes(payload)
            used.add(sequence_of(payload))
        sequence = max(used, default=0) + 1

        for line in prepare(dist, sequence, cert, key, now, previous, root):
            print(line)

        # Signatures first in latest/, because the .jws is the one that counts.
        files = sorted(dist.iterdir(), key=lambda p: ([".jws", ".json", ".pem"].index(p.suffix), p.name))
        for f in files:
            bucket.put(f"{PREFIX}/seq/{sequence}/{f.name}", f.read_bytes(), "public, max-age=31536000, immutable", new=True)
        for f in files:
            bucket.put(f"{PREFIX}/latest/{f.name}", f.read_bytes(), "public, max-age=60", new=False)
        for f in files:
            for where in (f"seq/{sequence}", "latest"):
                if bucket.get(f"{PREFIX}/{where}/{f.name}") != f.read_bytes():
                    raise PublishError(f"{PREFIX}/{where}/{f.name} is not what was uploaded")
    return sequence


def require_committed() -> None:
    """What is published must be in git: the entries, the certificates and the signer that validators pin."""
    paths = [str(ROOT), str(PKI)]
    changed = subprocess.run(
        ["git", "-C", str(ROOT), "status", "--porcelain", "--", *paths], check=True, capture_output=True, text=True
    ).stdout
    if changed:
        raise PublishError(f"commit these first:\n{changed.rstrip()}")


def access_token() -> str:
    try:
        return subprocess.run(["gcloud", "auth", "print-access-token"], check=True, capture_output=True, text=True).stdout.strip()
    except (OSError, subprocess.CalledProcessError) as exc:
        raise PublishError("no Google Cloud sign-in: run `gcloud auth login`") from exc


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--dry-run", action="store_true", help="stop before Google Cloud, leaving the signed lists in dist/")
    args = parser.parse_args(argv)
    now = dt.datetime.now(dt.timezone.utc).replace(microsecond=0)
    try:
        for path in (SIGNER_KEY, SIGNER_CERT):
            if not path.is_file():
                raise PublishError(f"{path} is missing (tools/make_signer.py makes the pair)")
        cert = x509.load_pem_x509_certificate(SIGNER_CERT.read_bytes())
        key = load_ec_key(SIGNER_KEY, ec.SECP384R1)
        if args.dry_run:
            for line in prepare(ROOT / "dist", 1, cert, key, now):
                print(line)
            print("dry run: signed lists are in dist/, numbered 1. Nothing uploaded, and history not checked")
            return 0
        require_committed()
        sequence = publish(Bucket(BUCKET, access_token()), cert, key, now)
    except (PublishError, jades.VerificationError, OSError, ValueError) as exc:
        print(f"not published: {exc}", file=sys.stderr)
        return 1
    print(f"published sequence {sequence} to gs://{BUCKET}/{PREFIX}/")
    return 0


if __name__ == "__main__":
    sys.exit(main())
