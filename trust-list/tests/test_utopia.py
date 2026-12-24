"""Utopia's own list, as opposed to the made-up ones the other tests use (tests/lists.yaml)."""

import datetime as dt
import json

from cryptography import x509

from trustlist.build import build_all
from trustlist.model import ROOT, load_config, load_entities
from trustlist.validate import Report, validate_dist, validate_sources


def test_utopia_publishes_only_its_own_list():
    config = load_config()
    assert {k: v["scheme_name"] for k, v in config["lists"].items()} == {"cawg-identity": "Utopia CAWG Identity Trust List"}
    assert "Utopia" in config["scheme_operator"]["name"]


def test_the_list_holds_the_root_in_pki():
    (entity,) = load_entities("cawg-identity")
    (service,) = entity.services
    root = x509.load_pem_x509_certificate((ROOT.parent / "pki/utopia-cawg-identity-root-g1.pem").read_bytes())
    assert service.cert == root
    assert service.history[0].since == root.not_valid_before_utc


def test_the_list_is_valid(tmp_path):
    now = dt.datetime.now(dt.timezone.utc).replace(microsecond=0)
    build_all(tmp_path, sequence=1, issued_at=now)
    report = Report()
    validate_sources(report, now)
    validate_dist(report, tmp_path)
    assert report.errors == []
    lote = json.loads((tmp_path / "UTOPIA-CAWG-IDENTITY-TRUST-LIST.json").read_text())["LoTE"]
    assert len(lote["TrustedEntitiesList"]) == 1
