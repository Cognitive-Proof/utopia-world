"""Build fixtures for checking docs/examples/verify.mjs in CI.

Usage: python tools/node_example_fixtures.py OUT_DIR

Creates OUT_DIR/{good,expired,swapped}/ with signed lists and the pinned signer.pem to use:
- good:    valid cert, iat signature, sequence 9 -> must pass (and fail with min sequence 10)
- expired: pinned cert expired yesterday, signed while it was valid -> must fail
- swapped: another list by the same signer, served under this list's file names -> must fail
"""

import datetime as dt
import json
import sys
from pathlib import Path

from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import ec

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
from tests.test_jades import make_signer_cert  # noqa: E402
from trustlist import jades  # noqa: E402
from trustlist.build import build_all  # noqa: E402
from trustlist.model import ROOT  # noqa: E402

NAME = "UTOPIA-CAWG-IDENTITY-TRUST-LIST"


def make(out: Path, not_before: dt.datetime, signed_at: dt.datetime, issued_at: dt.datetime, scheme_name: str | None = None) -> None:
    key = ec.generate_private_key(ec.SECP384R1())
    cert = make_signer_cert(key, not_before=not_before)
    build_all(out, 9, issued_at, root=ROOT)
    path = out / f"{NAME}.json"
    if scheme_name:
        lote = json.loads(path.read_text())
        lote["LoTE"]["ListAndSchemeInformation"]["SchemeName"][0]["value"] = scheme_name
        path.write_text(json.dumps(lote, indent=2) + "\n")
    (out / f"{NAME}.jws").write_text(jades.sign(path.read_bytes(), cert, jades.LocalSigner(key), signed_at))
    (out / "signer.pem").write_bytes(cert.public_bytes(serialization.Encoding.PEM))


if __name__ == "__main__":
    root = Path(sys.argv[1])
    now = dt.datetime.now(dt.timezone.utc).replace(microsecond=0)
    make(root / "good", now - dt.timedelta(days=1), now - dt.timedelta(minutes=5), now - dt.timedelta(hours=1))
    expired_from = now - dt.timedelta(days=366)
    make(root / "expired", expired_from, expired_from + dt.timedelta(days=10), now - dt.timedelta(hours=1))
    make(root / "swapped", now - dt.timedelta(days=1), now - dt.timedelta(minutes=5), now - dt.timedelta(hours=1), "Utopia Trusted Registry List")
    print(f"fixtures in {root}")
