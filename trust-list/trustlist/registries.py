"""The trusted registry list: which TRQP registry answers for each credential type, and since when.

Signed and published with the certificate lists, but in a format of its own (schemas/registry-list.schema.json), because
ETSI's is built around certificates. It names no issuers: those are each registry's to grant and withdraw.
"""

from __future__ import annotations

import datetime as dt
import json
from pathlib import Path

import jsonschema

from .model import ROOT, load_raw_entries

SCHEMA = ROOT / "schemas" / "registry-list.schema.json"
ENTRIES = "registries"  # entries/registries/


def _iso(t: dt.datetime) -> str:
    return t.astimezone(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def _time(text: str) -> dt.datetime:
    return dt.datetime.fromisoformat(text.replace("Z", "+00:00"))


def _schema_errors(instance, part: str | None = None) -> list[str]:
    schema = json.loads(SCHEMA.read_text())
    if part:
        schema = {"$schema": schema["$schema"], "$defs": schema["$defs"], "$ref": f"#/$defs/{part}"}
    errors = jsonschema.Draft202012Validator(schema).iter_errors(instance)
    return [f"{'/'.join(map(str, e.path)) or '(root)'}: {e.message}" for e in sorted(errors, key=lambda e: list(map(str, e.path)))]


def build(config: dict, sequence: int, issued_at: dt.datetime, root: Path = ROOT) -> dict:
    return {
        "type": config["registry_list"]["type"],
        "sequence": sequence,
        "issued": _iso(issued_at),
        "nextUpdate": _iso(issued_at + dt.timedelta(days=config["next_update_days"])),
        "registries": [raw for _, raw in load_raw_entries(ENTRIES, root)],
    }


def validate_sources(report, now: dt.datetime, root: Path = ROOT) -> None:
    authorities: dict[str, str] = {}
    periods: dict[tuple[str, str], list[tuple[dt.datetime, dt.datetime, str]]] = {}
    far = dt.datetime.max.replace(tzinfo=dt.timezone.utc)

    entries = load_raw_entries(ENTRIES, root)
    if not entries:
        report.error(f"entries/{ENTRIES}/: no registries")
    for path, raw in entries:
        where = f"entries/{ENTRIES}/{path.name}"
        if errors := _schema_errors(raw, "registry"):
            for e in errors:
                report.error(f"{where}: {e}")
            continue
        if raw["authority"] in authorities:
            report.error(f"{where}: {raw['authority']} is already in {authorities[raw['authority']]}")
        authorities[raw["authority"]] = where

        for role in raw["recognizedFor"]:
            what = f"{where}: {role['action']} {role['resource']}"
            try:
                since, until = _time(role["since"]), _time(role["until"]) if "until" in role else far
            except ValueError as exc:
                report.error(f"{what}: {exc}")
                continue
            if until <= since:
                report.error(f"{what}: 'until' must be after 'since'")
            # As on the other lists. A published 'until' can't be changed, so a date that is only planned doesn't belong here.
            for key, t in (("since", since), ("until", until)):
                if key in role and t > now:
                    report.error(f"{what}: '{key}' {role[key]} is in the future; merge it on or after that time")
            periods.setdefault((role["action"], role["resource"]), []).append((since, until, where))

    for (action, resource), found in periods.items():
        found.sort()
        for (_, until, first), (since, _, second) in zip(found, found[1:]):
            if since < until:
                report.error(f"{action} {resource}: two registries at the same time, in {first} and {second}")


def validate_built(report, path: Path) -> None:
    if not path.is_file():
        report.error(f"{path.name}: missing")
        return
    for e in _schema_errors(json.loads(path.read_text())):
        report.error(f"{path.name}: {e}")


def _roles(payload: dict) -> dict[tuple[str, str, str, str], str | None]:
    return {
        (r["authority"], role["action"], role["resource"], role["since"]): role.get("until")
        for r in payload["registries"]
        for role in r["recognizedFor"]
    }


def validate_history(report, name: str, previous: dict, built: dict, sequence: int) -> None:
    """A published role stays, with its dates. The one change it may get is an 'until', once."""
    new = _roles(built)
    for role, until in _roles(previous).items():
        authority, action, resource, since = role
        what = f"{name}: {authority} for {action} {resource} since {since} (published in sequence {sequence})"
        if role not in new:
            report.error(f"{what} is missing. Roles are never deleted or redated; add an 'until' instead")
        elif until is not None and new[role] != until:
            report.error(f"{what} ended {until}, now {new[role]}. A published 'until' can't be changed; add a new period")
