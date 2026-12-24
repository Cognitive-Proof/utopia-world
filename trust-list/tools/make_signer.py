"""Make the key that signs Utopia's lists, and its self-signed certificate.

The key goes to pki/private/trust-list/signer.key (ignored by git: back it up), the certificate to
pki/utopia-trust-list-signer.pem (commit it: validators pin it). Refuses to replace either.

Usage: python tools/make_signer.py
"""

from __future__ import annotations

import argparse
import datetime as dt
import sys
from pathlib import Path

from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.x509.oid import NameOID

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
from trustlist.keys import write_private_key  # noqa: E402
from trustlist.model import SIGNER_CERT, SIGNER_KEY  # noqa: E402

# Lists last 180 days and must not outlive the certificate. Whoever pins it has to pin the next one by hand.
VALIDITY = dt.timedelta(days=3 * 365)
SUBJECT = x509.Name(
    [
        x509.NameAttribute(NameOID.COUNTRY_NAME, "XX"),
        x509.NameAttribute(NameOID.ORGANIZATION_NAME, "Utopia World"),
        x509.NameAttribute(NameOID.ORGANIZATIONAL_UNIT_NAME, "Test: not for production trust"),
        x509.NameAttribute(NameOID.COMMON_NAME, "Utopia Trust List Signer G1"),
    ]
)


def make_cert(key: ec.EllipticCurvePrivateKey, now: dt.datetime, validity: dt.timedelta = VALIDITY) -> x509.Certificate:
    ski = x509.SubjectKeyIdentifier.from_public_key(key.public_key())
    return (
        x509.CertificateBuilder()
        .subject_name(SUBJECT)
        .issuer_name(SUBJECT)
        .public_key(key.public_key())
        .serial_number(x509.random_serial_number())
        .not_valid_before(now)
        .not_valid_after(now + validity)
        .add_extension(x509.BasicConstraints(ca=False, path_length=None), critical=True)
        .add_extension(
            x509.KeyUsage(
                digital_signature=True, content_commitment=False, key_encipherment=False,
                data_encipherment=False, key_agreement=False, key_cert_sign=False,
                crl_sign=False, encipher_only=False, decipher_only=False,
            ),
            critical=True,
        )
        .add_extension(ski, critical=False)
        .add_extension(x509.AuthorityKeyIdentifier.from_issuer_subject_key_identifier(ski), critical=False)
        .sign(key, hashes.SHA384())
    )


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--key", type=Path, default=SIGNER_KEY)
    parser.add_argument("--cert", type=Path, default=SIGNER_CERT)
    args = parser.parse_args(argv)
    for path in (args.key, args.cert):
        if path.exists():
            sys.exit(f"{path} exists; not replacing it")

    key = ec.generate_private_key(ec.SECP384R1())
    cert = make_cert(key, dt.datetime.now(dt.timezone.utc).replace(microsecond=0))
    write_private_key(args.key, key)
    args.cert.parent.mkdir(parents=True, exist_ok=True)
    args.cert.write_bytes(cert.public_bytes(serialization.Encoding.PEM))
    print(f"wrote {args.key}: back it up, and never commit it")
    print(f"wrote {args.cert}: valid until {cert.not_valid_after_utc:%Y-%m-%d}")
    print(f"SHA-256 {cert.fingerprint(hashes.SHA256()).hex(':').upper()}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
