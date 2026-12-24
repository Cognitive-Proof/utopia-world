# Utopia's trust lists

| List | Names | Today |
|---|---|---|
| **Utopia CAWG Identity Trust List** | the authorities whose certificates may sign CAWG identity assertions | the Utopia CA's root, `pki/utopia-cawg-identity-root-g1.pem` |
| **Utopia C2PA Trust List** | the authorities whose certificates may sign C2PA claims | the root for Utopia's own services, `pki/utopia-c2pa-root-g1.pem` |

Everything here is for testing: never trust the lists outside Utopia.

**Not published yet.** The key and certificates exist, but no bucket or server does: see [First publish](#first-publish).

A person signs and publishes the lists from their own computer (why: [`PLAN.md`](../PLAN.md#signing-the-lists-locally-for-now)).
The pipeline is a copy of Cognitive Proof's ([`SOURCE`](SOURCE) says which version), changed for that.

| | |
|---|---|
| `config/lists.yaml` | the operator, the lists' names, days until each issue runs out |
| `entries/`, `certs/` | who is on each list, and their certificates |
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

## Changing a list

Put the certificate in `certs/<list>/<entity>/` and add `entries/<list>/<entity>.yaml`, like
[`utopia-ca.yaml`](entries/cawg-identity/utopia-ca.yaml). Commit, then [publish](#publishing).

To stop trusting an authority, **add** an `untrusted` status under its `status_history`. Never delete an entry or change
its past: older signatures are judged by it, and validation refuses. A `since` in the future is refused too, because
the last status applies as soon as it is published.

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
same key, or add `--key` to certify a key the service already has. Only for Utopia's own services. There is no way to
revoke one certificate yet.

## Tests

```bash
.venv/bin/python -m pytest -q
```

## First publish

The first two steps make something in Google Cloud or at Cloudflare. None has been done.

1. **Bucket and server.** `deploy/trust-list/deploy.sh`, from the top of the repository.
2. **DNS.** At Cloudflare, a `trust` CNAME to `ghs.googlehosted.com`, DNS only.
3. **Publish**, as above.
4. **Monitor.** Set the GitHub variable `TRUST_LIST_BASE_URL` to `https://trust.utopia-world.dev`, then run
   "Trust list: monitor".
5. **Use them.** Show the signer's fingerprint on the landing page, and set `trust.utopia-world.dev` live in
   `site/src/sites.ts`. Pin the signer in the Utopia Verifier (`src/trustlist.ts` in `utopia-verifier`).
