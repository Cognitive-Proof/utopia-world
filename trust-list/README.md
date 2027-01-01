# Utopia's trust lists

| List | Names | Today |
|---|---|---|
| **Utopia CAWG Identity Trust List** | the authorities whose certificates may sign CAWG identity assertions | the Utopia CA's root, `pki/utopia-cawg-identity-root-g1.pem` |
| **Utopia C2PA Trust List** | the authorities whose certificates may sign C2PA claims | the root for Utopia's own services, `pki/utopia-c2pa-root-g1.pem` |
| **Utopia Trusted Registry List** | which TRQP registry to ask about each credential type | the performers, citizenship and health registries |

Everything here is for testing: never trust the lists outside Utopia.

**Live** at `https://trust.utopia-world.dev` since 24 December 2026, the registry list since 31 December. This issue, sequence 2, runs out on **30 June 2027**.

A person signs and publishes the lists from their own computer (why: [`PLAN.md`](../PLAN.md#signing-the-lists-locally-for-now)).
The pipeline is a copy of Cognitive Proof's ([`SOURCE`](SOURCE) says which version), changed for that.

| | |
|---|---|
| `config/lists.yaml` | the operator, the lists' names, days until each issue runs out |
| `entries/`, `certs/` | who is on each list, and the certificate lists' certificates |
| `schemas/registry-list.schema.json` | the format of the registry list, which isn't ETSI's |
| `trustlist/` | build, validate, sign, publish, verify, monitor |
| `tools/make_signer.py` | makes the key that signs the lists, once |
| `tools/c2pa_ca.py` | makes the C2PA root, once, and certifies Utopia's services under it |
| `docs/examples/verify.mjs` | checks the published lists, in Node |
| `../services/trust-list/` | the server at `trust.utopia-world.dev`; the bucket is private, because the organization forbids public ones |
| `../.github/workflows/trust-list-*.yml` | test, monitor |

## Using the lists

`https://trust.utopia-world.dev/v1/latest/UTOPIA-CAWG-IDENTITY-TRUST-LIST.jws` is a signed list, and
`UTOPIA-C2PA-TRUST-LIST.jws` beside it is the other. `.json` is the same list to read. `.pem` has the authorities trusted now, but isn't signed. `/v1/seq/<N>/` keeps every version.

Trust comes from the signer's certificate, `pki/utopia-trust-list-signer.pem` in this repo. Pin it from here, not from
the server. Then, for each list:

1. Accept only `alg: ES384`. Refuse any `crit`.
2. `x5c[0]` must be the pinned certificate, byte for byte, and `x5t#S256` must match it.
3. The pinned certificate must be valid now and at the signing time, `iat`.
4. The signature must verify.
5. `SchemeName` (`en`) must be the name of the list you asked for, from the table above. One key signs them all.
6. `NextUpdate` must not have passed.
7. Keep the highest `LoTESequenceNumber` you have accepted, and refuse a lower one. Numbers can skip.
8. Use the signed payload. An authority is trusted now only if its `ServiceStatus` ends in `/trusted`; for an older
   signature, look at what its status was then, in `ServiceHistory`.

```bash
python -m trustlist.verify --base-url https://trust.utopia-world.dev/v1/latest
```

### The registry list

`UTOPIA-TRUSTED-REGISTRY-LIST.jws` is small JSON of its own: `type`, `sequence`, `issued`, `nextUpdate` and `registries`.
Checks 1 to 4 are the same. Then:

5. `type` must be `UtopiaTrustedRegistryList`.
6. `nextUpdate` must not have passed.
7. Keep the highest `sequence` you have accepted, and refuse a lower one.
8. Find the registry whose `recognizedFor` has your exact `action` and `resource` (the credential type) at the time you
   are asking about: from `since`, and before `until` if there is one. There is never more than one. None means nobody is
   recognized for that type.
9. Ask that registry's `endpoint`, with its `authority` as the `authority_id`, whether the issuer was authorized. The list
   doesn't name issuers.

## Changing a list

Put the certificate in `certs/<list>/<entity>/` and add `entries/<list>/<entity>.yaml`, like
[`utopia-ca.yaml`](entries/cawg-identity/utopia-ca.yaml). Commit, then [publish](#publishing).

To stop trusting an authority, **add** an `untrusted` status under its `status_history`. Never delete an entry or change
its past: older signatures are judged by it, and validation refuses. A `since` in the future is refused too, because
the last status applies as soon as it is published.

A registry has a file in `entries/registries/`, like [`performers.yaml`](entries/registries/performers.yaml). To end what
it is recognized for, add an `until`. Validation refuses a published role that is deleted or redated, an `until` that is
changed, a date in the future, and two registries for the same type at the same time.

## Publishing

Set up once, in this folder:

```bash
python3 -m venv .venv && .venv/bin/pip install -r requirements.txt
```

Try it. This does everything but contact Google Cloud, and leaves the signed lists in `dist/`:

```bash
.venv/bin/python -m trustlist.publish --dry-run
```

Publish, signed in to `gcloud` as someone who may write to the bucket:

```bash
.venv/bin/python -m trustlist.publish
```

It refuses if anything in `trust-list/` or `pki/` isn't committed, or if a list drops or rewrites what was published
before. If it stops half-way, run it again.

**Each issue lasts 180 days, and nothing renews it.** Publish again before then, or validators refuse the lists. A check
every 6 hours opens a GitHub issue when 21 days are left.

**The key** is `pki/private/trust-list/signer.key`, only on the computer that made it. Keep a backup somewhere safe.
Whoever has it can sign a list. If it is lost or stolen, everyone who pinned its certificate has to pin a new one. The
certificate lasts until 23 December 2029, and publishing stops 180 days before that.

## Certificates for Utopia's services

A service that signs C2PA manifests gets its own key and certificate, for a year:

```bash
.venv/bin/python tools/c2pa_ca.py issue type-o "Type-O"
```

The key goes to `pki/private/c2pa/type-o.key`, the chain to `pki/c2pa/type-o.chain.pem`. Run it again to renew with the
same key. For a new Ed25519 key instead of P-256, add `--ed25519`; to certify a key the service already has, `--key`. Only for Utopia's own services. There is no way to
revoke one certificate yet.

## Tests

```bash
.venv/bin/python -m pytest -q
```

## Setup

Done on 24 December 2026: the bucket and server (`deploy/trust-list/deploy.sh`), the `trust` CNAME at Cloudflare
(`ghs.googlehosted.com`, DNS only), the first publish, and the monitor. "Trust list: monitor" runs from `main`, and needs
the GitHub variable `TRUST_LIST_BASE_URL`, set to `https://trust.utopia-world.dev`.

The Utopia Verifier has used both lists since 31 December 2026. It pins the signer in `src/list-signer.pem` and
`src/trustlist.ts` of `utopia-verifier`, so a new signer has to be pinned there too. If the lists run out, it trusts
nobody through them.
