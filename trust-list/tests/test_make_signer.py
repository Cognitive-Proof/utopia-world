import stat

import pytest
from cryptography import x509
from cryptography.hazmat.primitives.asymmetric import ec

from tools.make_signer import VALIDITY, main
from trustlist.keys import load_ec_key


def test_makes_a_key_and_its_certificate_once(tmp_path):
    key_path, cert_path = tmp_path / "private/signer.key", tmp_path / "signer.pem"
    args = ["--key", str(key_path), "--cert", str(cert_path)]
    assert main(args) == 0

    key = load_ec_key(key_path, ec.SECP384R1)
    assert stat.S_IMODE(key_path.stat().st_mode) == 0o600
    cert = x509.load_pem_x509_certificate(cert_path.read_bytes())
    cert.verify_directly_issued_by(cert)
    assert cert.public_key() == key.public_key()
    assert cert.not_valid_after_utc - cert.not_valid_before_utc == VALIDITY
    assert not cert.extensions.get_extension_for_class(x509.BasicConstraints).value.ca
    ku = cert.extensions.get_extension_for_class(x509.KeyUsage).value
    assert ku.digital_signature and not ku.key_cert_sign
    assert not any(isinstance(e.value, x509.ExtendedKeyUsage) for e in cert.extensions)  # EKU left open

    before = key_path.read_bytes()
    with pytest.raises(SystemExit, match="not replacing"):
        main(args)
    assert key_path.read_bytes() == before


def test_a_key_on_another_curve_is_refused(tmp_path):
    main(["--key", str(tmp_path / "k"), "--cert", str(tmp_path / "c")])
    with pytest.raises(ValueError, match="secp256r1"):
        load_ec_key(tmp_path / "k", ec.SECP256R1)
