import copy
import datetime as dt
import json
import shutil

import pytest
import yaml
from cryptography.hazmat.primitives.asymmetric import ec

from tests.test_jades import make_signer_cert
from tests.test_publish import storage  # noqa: F401  (fixture)
from tests.test_trustlist import NOW, repo, source_errors  # noqa: F401  (fixture)
from trustlist import jades
from trustlist.build import build_all
from trustlist.model import ROOT, load_config
from trustlist.monitor import check
from trustlist.publish import PublishError, publish
from trustlist.sign import sign_dist
from trustlist.verify import verify_list

KEY = ec.generate_private_key(ec.SECP384R1())
CERT = make_signer_cert(KEY, not_before=NOW - dt.timedelta(days=1))
LIST = "UTOPIA-TRUSTED-REGISTRY-LIST"
CARD = "https://a.example.com/credentials/Card/v1"
ROLE = {"action": "issue", "resource": CARD, "since": "2026-01-01T00:00:00Z"}


def write(root, slug, *roles, **changes):
    entry = {
        "authority": f"did:web:{slug}.example.com", "name": slug, "endpoint": f"https://{slug}.example.com",
        "recognizedFor": copy.deepcopy(list(roles)), **changes,
    }
    path = root / f"entries/registries/{slug}.yaml"
    path.parent.mkdir(exist_ok=True)
    path.write_text(yaml.safe_dump(entry))


@pytest.fixture
def world(repo):  # noqa: F811
    """The other tests' lists, and a registry list with one registry."""
    with (repo / "config/lists.yaml").open("a") as f:
        f.write(f"\nregistry_list:\n  type: UtopiaTrustedRegistryList\n  basename: {LIST}\n")
    write(repo, "a", ROLE)
    return repo


def test_published_with_the_others_and_verifies(world, storage, tmp_path):  # noqa: F811
    assert publish(storage, CERT, KEY, NOW, world) == 1
    assert publish(storage, CERT, KEY, NOW, world) == 2
    names = {n.removeprefix("v1/latest/") for n in storage.objects if n.startswith("v1/latest/")}
    assert {f"{LIST}.json", f"{LIST}.jws"} <= names and f"{LIST}.pem" not in names
    for name in names:
        (tmp_path / name).write_bytes(storage.objects[f"v1/latest/{name}"])
    cfg = load_config(world)["registry_list"]
    assert "OK (seq 2" in verify_list(str(tmp_path), cfg, CERT, NOW, write_pem=tmp_path / "pem")
    assert not (tmp_path / "pem" / f"{LIST}.pem").exists()
    payload = json.loads((tmp_path / f"{LIST}.json").read_text())
    assert payload["registries"][0]["recognizedFor"] == [ROLE]
    assert (payload["issued"], payload["nextUpdate"]) == ("2026-10-20T12:00:00Z", "2026-11-19T12:00:00Z")


def test_no_list_passes_for_another(world):
    """One key signs them all."""
    dist = world / "dist"
    build_all(dist, 1, NOW, world)
    sign_dist(dist, CERT, jades.LocalSigner(KEY), NOW, world)
    config = load_config(world)
    for source, target, cfg in (
        ("C2PA-TRUST-LIST", LIST, config["registry_list"]),
        (LIST, "C2PA-TSA-TRUST-LIST", config["lists"]["tsa"]),
    ):
        for ext in ("json", "jws"):
            shutil.copy(dist / f"{source}.{ext}", world / f"{target}.{ext}")
        with pytest.raises(jades.VerificationError, match="wrong list"):
            verify_list(str(world), cfg, CERT, NOW)


def test_stale_is_refused_and_the_monitor_warns_first(world):
    dist = world / "dist"
    build_all(dist, 1, NOW, world)
    sign_dist(dist, CERT, jades.LocalSigner(KEY), NOW, world)
    with pytest.raises(jades.VerificationError, match="stale"):
        verify_list(str(dist), load_config(world)["registry_list"], CERT, NOW + dt.timedelta(days=31))
    problems = check(str(dist), CERT, NOW + dt.timedelta(days=25), world).problems
    assert any(p.startswith(LIST) and "publish again" in p for p in problems)


@pytest.mark.parametrize("role, changes, error", [
    ({**ROLE, "resource": "https://a.example.com"}, {}, "resource"),
    ({**ROLE, "since": "2026-01-01"}, {}, "since"),
    ({**ROLE, "since": "2026-02-30T00:00:00Z"}, {}, "day"),
    ({**ROLE, "since": "2027-01-01T00:00:00Z"}, {}, "in the future"),
    ({**ROLE, "until": "2027-01-01T00:00:00Z"}, {}, "in the future"),
    ({**ROLE, "until": ROLE["since"]}, {}, "after 'since'"),
    (ROLE, {"endpoint": "http://a.example.com"}, "endpoint"),
    (ROLE, {"endpoint": "https://a.example.com/"}, "endpoint"),
    (ROLE, {"recognised": []}, "recognised"),
])
def test_bad_entries_are_refused(world, role, changes, error):
    write(world, "a", role, **changes)
    assert any(error in e for e in source_errors(world))


def test_one_registry_at_a_time(world):
    write(world, "b", {**ROLE, "since": "2026-05-01T00:00:00Z"})
    assert any("two registries at the same time" in e for e in source_errors(world))
    # Handing over at one moment is fine.
    write(world, "a", {**ROLE, "until": "2026-05-01T00:00:00Z"})
    assert source_errors(world) == []


def test_one_entry_for_each_registry(world):
    write(world, "b", {**ROLE, "resource": CARD + "b"}, authority="did:web:a.example.com")
    assert any("is already in" in e for e in source_errors(world))


def test_a_published_role_can_end_but_not_change(world, storage):  # noqa: F811
    publish(storage, CERT, KEY, NOW, world)
    other = {**ROLE, "resource": CARD + "b"}
    for roles in ([other], [{**ROLE, "since": "2026-02-01T00:00:00Z"}]):
        write(world, "a", *roles)
        with pytest.raises(PublishError, match="not valid"):
            publish(storage, CERT, KEY, NOW, world)
    ended = {**ROLE, "until": "2026-06-01T00:00:00Z"}
    write(world, "a", ended, other)
    publish(storage, CERT, KEY, NOW, world)
    for role in (ROLE, {**ROLE, "until": "2026-07-01T00:00:00Z"}):
        write(world, "a", role, other)
        with pytest.raises(PublishError, match="not valid"):
            publish(storage, CERT, KEY, NOW, world)


def test_utopias_own():
    """Each type as its registry and issuer spell it: TRQP compares them exactly."""
    found = {
        (raw["authority"], role["action"], role["resource"])
        for raw in (yaml.safe_load(p.read_text()) for p in (ROOT / "entries/registries").glob("*.yaml"))
        for role in raw["recognizedFor"]
    }
    assert found == {
        ("did:web:performers-registry.utopia-world.dev", "issue", "https://autra.utopia-world.dev/credentials/AUTRAMembership/v1"),
        ("did:web:citizenship-registry.utopia-world.dev", "issue", "https://citizens.utopia-world.dev/credentials/CitizenCard/v1"),
        ("did:web:health-registry.utopia-world.dev", "issue", "https://hospital.utopia-world.dev/credentials/LabResult/v1"),
    }
