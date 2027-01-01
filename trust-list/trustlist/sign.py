"""Sign each built list JSON in a directory, writing <basename>.jws next to it.

Usage: python -m trustlist.sign --dist dist

The key and its certificate are those tools/make_signer.py makes.
"""

from __future__ import annotations

import argparse
import datetime as dt
import sys
from pathlib import Path

from cryptography import x509
from cryptography.hazmat.primitives.asymmetric import ec

from . import jades
from .keys import load_ec_key
from .model import ROOT, SIGNER_CERT, SIGNER_KEY, all_lists, load_config


def sign_dist(dist: Path, cert: x509.Certificate, signer: jades.Signer, now: dt.datetime, root: Path = ROOT) -> list[Path]:
    # A list can't be verified once this certificate has expired, whatever its own NextUpdate says.
    lifetime = dt.timedelta(days=load_config(root)["next_update_days"])
    remaining = cert.not_valid_after_utc - now
    if remaining < lifetime:
        raise SystemExit(
            f"signer certificate expires {cert.not_valid_after_utc:%Y-%m-%d} "
            f"({remaining.days} days left; a list lasts {lifetime.days}). Renew it before publishing."
        )
    written = []
    for list_cfg in all_lists(load_config(root)):
        json_path = dist / f"{list_cfg['basename']}.json"
        jws_path = dist / f"{list_cfg['basename']}.jws"
        jws_path.write_text(jades.sign(json_path.read_bytes(), cert, signer, now) + "\n", encoding="ascii")
        written.append(jws_path)
    return written


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--dist", type=Path, default=ROOT / "dist")
    parser.add_argument("--key", type=Path, default=SIGNER_KEY)
    parser.add_argument("--cert", type=Path, default=SIGNER_CERT)
    args = parser.parse_args(argv)

    cert = x509.load_pem_x509_certificate(args.cert.read_bytes())
    now = dt.datetime.now(dt.timezone.utc).replace(microsecond=0)
    for path in sign_dist(args.dist, cert, jades.LocalSigner(load_ec_key(args.key, ec.SECP384R1)), now):
        print(f"signed {path}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
