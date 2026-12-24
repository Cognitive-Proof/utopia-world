"""Utopia's own lists, as opposed to the made-up ones the other tests use (tests/lists.yaml)."""

import datetime as dt
import json

import pytest
from cryptography import x509

from trustlist.build import build_all
from trustlist.model import PKI, load_config, load_entities
from trustlist.validate import Report, validate_dist, validate_sources

ROOTS = {"cawg-identity": "utopia-cawg-identity-root-g1.pem", "claim-signing": "utopia-c2pa-root-g1.pem"}


def test_utopia_publishes_only_its_own_lists():
    config = load_config()
    assert {k: v["scheme_name"] for k, v in config["lists"].items()} == {
        "cawg-identity": "Utopia CAWG Identity Trust List",
        "claim-signing": "Utopia C2PA Trust List",
    }
    assert "Utopia" in config["scheme_operator"]["name"]


@pytest.mark.parametrize("list_id", ROOTS)
def test_each_list_holds_its_root_in_pki(list_id):
    (entity,) = load_entities(list_id)
    (service,) = entity.services
    root = x509.load_pem_x509_certificate((PKI / ROOTS[list_id]).read_bytes())
    assert service.cert == root
    assert service.history[0].since == root.not_valid_before_utc


def test_the_two_roots_share_no_key():
    """Anyone can get a CAWG certificate by email. None may chain to a root trusted for claim signing."""
    keys = [load_entities(list_id)[0].services[0].cert.public_key() for list_id in ROOTS]
    assert keys[0] != keys[1]


def test_the_lists_are_valid(tmp_path):
    now = dt.datetime.now(dt.timezone.utc).replace(microsecond=0)
    build_all(tmp_path, sequence=1, issued_at=now)
    report = Report()
    validate_sources(report, now)
    validate_dist(report, tmp_path)
    assert report.errors == []
    for list_cfg in load_config()["lists"].values():
        lote = json.loads((tmp_path / f"{list_cfg['basename']}.json").read_text())["LoTE"]
        assert len(lote["TrustedEntitiesList"]) == 1
