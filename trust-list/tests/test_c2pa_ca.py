import pytest
from cryptography import x509
from cryptography.hazmat.primitives.asymmetric import ed25519

from tools.c2pa_ca import CLAIM_SIGNING, main
from trustlist.keys import write_private_key


@pytest.fixture
def pki(tmp_path):
    assert main(["--pki", str(tmp_path), "root"]) == 0
    return tmp_path


def chain(pki, host):
    return x509.load_pem_x509_certificates((pki / f"c2pa/{host}.chain.pem").read_bytes())


def test_issues_a_claim_signing_certificate(pki):
    main(["--pki", str(pki), "issue", "type-o", "Type-O"])
    leaf, root = chain(pki, "type-o")
    leaf.verify_directly_issued_by(root)
    ext = leaf.extensions
    assert not ext.get_extension_for_class(x509.BasicConstraints).value.ca
    assert CLAIM_SIGNING in ext.get_extension_for_class(x509.ExtendedKeyUsage).value
    ku = ext.get_extension_for_class(x509.KeyUsage)
    assert ku.critical and ku.value.digital_signature and not ku.value.key_cert_sign
    assert ext.get_extension_for_class(x509.SubjectAlternativeName).value.get_values_for_type(
        x509.UniformResourceIdentifier
    ) == ["https://type-o.utopia-world.dev/"]


def test_renewing_keeps_the_key(pki):
    args = ["--pki", str(pki), "issue", "type-o", "Type-O"]
    main(args)
    first = chain(pki, "type-o")[0]
    main(args)
    again = chain(pki, "type-o")[0]
    assert again.public_key() == first.public_key() and again.serial_number != first.serial_number


def test_certifies_a_key_the_service_has(pki, tmp_path):
    key = ed25519.Ed25519PrivateKey.generate()
    write_private_key(tmp_path / "claim.key", key)
    main(["--pki", str(pki), "issue", "film-registry", "Utopia Film Registry", "--key", str(tmp_path / "claim.key")])
    assert chain(pki, "film-registry")[0].public_key() == key.public_key()


def test_makes_an_ed25519_key_when_asked(pki):
    args = ["--pki", str(pki), "issue", "film-registry", "Utopia Film Registry"]
    main([*args, "--ed25519"])
    first = chain(pki, "film-registry")[0]
    assert isinstance(first.public_key(), ed25519.Ed25519PublicKey)
    main(args)  # renewing keeps it
    assert chain(pki, "film-registry")[0].public_key() == first.public_key()


def test_never_replaces_the_root(pki):
    with pytest.raises(SystemExit, match="not replacing"):
        main(["--pki", str(pki), "root"])


@pytest.mark.parametrize("host", ["../x", "a.b", "", "Type-O"])
def test_bad_host_refused(pki, host):
    with pytest.raises(SystemExit):
        main(["--pki", str(pki), "issue", host, "X"])
