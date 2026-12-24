"""Utopia's C2PA root, and the claim-signing certificates it issues to Utopia's own services.

  python tools/c2pa_ca.py root
      Once. Key: pki/private/utopia-c2pa-root-g1.key (back it up). Certificate: pki/utopia-c2pa-root-g1.pem.

  python tools/c2pa_ca.py issue type-o "Type-O"
      Certifies pki/private/c2pa/type-o.key, making it if missing: P-256, or Ed25519 with --ed25519. --key names
      another, e.g. one the service already has. The chain (leaf, then root) goes to pki/c2pa/type-o.chain.pem.

Nothing issued here can be revoked on its own: there is no OCSP responder.
"""

from __future__ import annotations

import argparse
import datetime as dt
import re
import sys
from pathlib import Path

from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec, ed25519
from cryptography.x509.oid import NameOID

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
from trustlist.keys import load_ec_key, write_private_key  # noqa: E402
from trustlist.model import PKI  # noqa: E402

ROOT_VALIDITY = dt.timedelta(days=3652)
LEAF_VALIDITY = dt.timedelta(days=365)
CLAIM_SIGNING = x509.ObjectIdentifier("1.3.6.1.4.1.62558.2.1")  # c2pa-kp-claimSigning
DOCUMENT_SIGNING = x509.ObjectIdentifier("1.3.6.1.5.5.7.3.36")  # for validators older than claimSigning


def name(common_name: str) -> x509.Name:
    return x509.Name(
        [
            x509.NameAttribute(NameOID.COUNTRY_NAME, "XX"),
            x509.NameAttribute(NameOID.ORGANIZATION_NAME, "Utopia World"),
            x509.NameAttribute(NameOID.ORGANIZATIONAL_UNIT_NAME, "Test: not for production trust"),
            x509.NameAttribute(NameOID.COMMON_NAME, common_name),
        ]
    )


def key_usage(ca: bool) -> x509.KeyUsage:
    return x509.KeyUsage(
        digital_signature=not ca, content_commitment=False, key_encipherment=False, data_encipherment=False,
        key_agreement=False, key_cert_sign=ca, crl_sign=ca, encipher_only=False, decipher_only=False,
    )


def make_root(key: ec.EllipticCurvePrivateKey, now: dt.datetime) -> x509.Certificate:
    subject = name("Utopia C2PA Root CA G1")
    return (
        x509.CertificateBuilder()
        .subject_name(subject)
        .issuer_name(subject)
        .public_key(key.public_key())
        .serial_number(x509.random_serial_number())
        .not_valid_before(now)
        .not_valid_after(now + ROOT_VALIDITY)
        .add_extension(x509.BasicConstraints(ca=True, path_length=None), critical=True)
        .add_extension(key_usage(ca=True), critical=True)
        .add_extension(x509.SubjectKeyIdentifier.from_public_key(key.public_key()), critical=False)
        .sign(key, hashes.SHA256())
    )


def issue_leaf(
    root: x509.Certificate, root_key: ec.EllipticCurvePrivateKey, public_key, common_name: str, origin: str, now: dt.datetime
) -> x509.Certificate:
    if root.public_key() != root_key.public_key():
        raise ValueError("the root key is not the root certificate's")
    root_ski = root.extensions.get_extension_for_class(x509.SubjectKeyIdentifier).value
    return (
        x509.CertificateBuilder()
        .subject_name(name(common_name))
        .issuer_name(root.subject)
        .public_key(public_key)
        .serial_number(x509.random_serial_number())
        .not_valid_before(now)
        .not_valid_after(min(now + LEAF_VALIDITY, root.not_valid_after_utc))
        .add_extension(x509.BasicConstraints(ca=False, path_length=None), critical=True)
        .add_extension(key_usage(ca=False), critical=True)
        .add_extension(x509.ExtendedKeyUsage([CLAIM_SIGNING, DOCUMENT_SIGNING]), critical=False)
        .add_extension(x509.SubjectAlternativeName([x509.UniformResourceIdentifier(origin)]), critical=False)
        .add_extension(x509.SubjectKeyIdentifier.from_public_key(public_key), critical=False)
        .add_extension(x509.AuthorityKeyIdentifier.from_issuer_subject_key_identifier(root_ski), critical=False)
        .sign(root_key, hashes.SHA256())
    )


def pem(cert: x509.Certificate) -> bytes:
    return cert.public_bytes(serialization.Encoding.PEM)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--pki", type=Path, default=PKI, help="for tests")
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("root")
    issue = commands.add_parser("issue")
    issue.add_argument("host", help="the service's name under utopia-world.dev, e.g. type-o")
    issue.add_argument("name", help='the name validators show, e.g. "Type-O"')
    issue.add_argument("--key", type=Path, help="the service's private key, if it has one (P-256 or Ed25519)")
    issue.add_argument("--ed25519", action="store_true", help="if the key is missing, make an Ed25519 one")
    args = parser.parse_args(argv)

    now = dt.datetime.now(dt.timezone.utc).replace(microsecond=0)
    root_key_path = args.pki / "private" / "utopia-c2pa-root-g1.key"
    root_path = args.pki / "utopia-c2pa-root-g1.pem"

    if args.command == "root":
        for path in (root_key_path, root_path):
            if path.exists():
                sys.exit(f"{path} exists; not replacing it")
        root_key = ec.generate_private_key(ec.SECP256R1())
        root = make_root(root_key, now)
        write_private_key(root_key_path, root_key)
        root_path.write_bytes(pem(root))
        print(f"wrote {root_key_path}: back it up, and never commit it")
        print(f"wrote {root_path}: SHA-256 {root.fingerprint(hashes.SHA256()).hex(':').upper()}")
        return 0

    if not re.fullmatch(r"[a-z0-9]+(-[a-z0-9]+)*", args.host):
        parser.error(f"{args.host!r} is not a host name under utopia-world.dev")
    root = x509.load_pem_x509_certificate(root_path.read_bytes())
    root_key = load_ec_key(root_key_path, ec.SECP256R1)
    key_path = args.key or args.pki / "private" / "c2pa" / f"{args.host}.key"
    if not key_path.exists():
        if args.key:
            sys.exit(f"{key_path}: no such file")
        made = ed25519.Ed25519PrivateKey.generate() if args.ed25519 else ec.generate_private_key(ec.SECP256R1())
        write_private_key(key_path, made)
        print(f"wrote {key_path}")
    key = serialization.load_pem_private_key(key_path.read_bytes(), password=None)
    if not isinstance(key, ed25519.Ed25519PrivateKey) and not (
        isinstance(key, ec.EllipticCurvePrivateKey) and isinstance(key.curve, ec.SECP256R1)
    ):
        sys.exit(f"{key_path}: expected a P-256 or Ed25519 key")
    leaf = issue_leaf(root, root_key, key.public_key(), args.name, f"https://{args.host}.utopia-world.dev/", now)
    chain = args.pki / "c2pa" / f"{args.host}.chain.pem"
    chain.parent.mkdir(exist_ok=True)
    chain.write_bytes(pem(leaf) + pem(root))
    print(f"wrote {chain}: valid until {leaf.not_valid_after_utc:%Y-%m-%d}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
