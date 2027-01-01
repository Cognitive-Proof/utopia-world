"""Build fixtures for checking docs/examples/verify.mjs in CI.

Usage: python tools/node_example_fixtures.py OUT_DIR

Creates OUT_DIR/{good,expired,swapped}/ with signed lists and the pinned signer.pem to use:
- good:    valid cert, iat signature, sequence 9 -> must pass (and fail with min sequence 10)
- expired: pinned cert expired yesterday, signed while it was valid -> must fail
- swapped: the C2PA list, by the same signer, served under the CAWG list's file names -> must fail
"""

import datetime as dt
import shutil
import sys
from pathlib import Path

from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import ec

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
from tests.test_jades import make_signer_cert  # noqa: E402
from trustlist import jades  # noqa: E402
from trustlist.build import build_all  # noqa: E402
from trustlist.model import ROOT, all_lists, load_config  # noqa: E402


def make(out: Path, not_before: dt.datetime, signed_at: dt.datetime, issued_at: dt.datetime, swap: bool = False) -> None:
    key = ec.generate_private_key(ec.SECP384R1())
    cert = make_signer_cert(key, not_before=not_before)
    build_all(out, 9, issued_at, root=ROOT)
    for cfg in all_lists(load_config()):
        payload = (out / f"{cfg['basename']}.json").read_bytes()
        (out / f"{cfg['basename']}.jws").write_text(jades.sign(payload, cert, jades.LocalSigner(key), signed_at))
    if swap:
        for ext in ("json", "jws"):
            shutil.copy(out / f"UTOPIA-C2PA-TRUST-LIST.{ext}", out / f"UTOPIA-CAWG-IDENTITY-TRUST-LIST.{ext}")
    (out / "signer.pem").write_bytes(cert.public_bytes(serialization.Encoding.PEM))


if __name__ == "__main__":
    root = Path(sys.argv[1])
    now = dt.datetime.now(dt.timezone.utc).replace(microsecond=0)
    make(root / "good", now - dt.timedelta(days=1), now - dt.timedelta(minutes=5), now - dt.timedelta(hours=1))
    expired_from = now - dt.timedelta(days=366)
    make(root / "expired", expired_from, expired_from + dt.timedelta(days=10), now - dt.timedelta(hours=1))
    make(root / "swapped", now - dt.timedelta(days=1), now - dt.timedelta(minutes=5), now - dt.timedelta(hours=1), swap=True)
    print(f"fixtures in {root}")
