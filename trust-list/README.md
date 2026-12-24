# Utopia's trust list

The **Utopia CAWG Identity Trust List** names the certificate authorities whose certificates may sign CAWG identity
assertions in Utopia World. Today that is one: the Utopia root, `pki/utopia-cawg-identity-root-g1.pem`. Everything here
is for testing: never trust the list outside Utopia.

**Not published yet.** The pipeline is built and tested on one computer, with a throwaway signing key. No key, bucket or
server exists in Google Cloud: see [First publish](#first-publish).

It is a copy of Cognitive Proof's pipeline ([`SOURCE`](SOURCE) says which version), with Utopia as the operator.

| | |
|---|---|
| `config/lists.yaml` | the operator, the list's name, days until each issue runs out |
| `entries/`, `certs/` | who is on the list, and their certificates |
| `trustlist/` | build, validate, sign, verify, monitor |
| `infra/` | Terraform: the signing key, the bucket, and GitHub's access to them |
| `docs/examples/verify.mjs` | checks the published list, in Node |
| `../services/trust-list/` | the server at `trust.utopia-world.dev`; the bucket is private, because the organization forbids public ones |
| `../.github/workflows/trust-list-*.yml` | test, publish, monitor |

## Using the list

`https://trust.utopia-world.dev/v1/latest/UTOPIA-CAWG-IDENTITY-TRUST-LIST.jws` is the signed list. `.json` is the same
list to read. `.pem` has the authorities trusted now, but isn't signed. `/v1/seq/<N>/` keeps every version.

Trust comes from the signer's certificate, `pki/utopia-trust-list-signer.pem` in this repo. Pin it from here, not from
the server. Then, for each list:

1. Accept only `alg: ES384`. Refuse any `crit`.
2. `x5c[0]` must be the pinned certificate, byte for byte, and `x5t#S256` must match it.
3. The pinned certificate must be valid now and at the signing time, `iat`.
4. The signature must verify.
5. `SchemeName` (`en`) must be `Utopia CAWG Identity Trust List`. The same key may sign other lists later.
6. `NextUpdate` must not have passed.
7. Keep the highest `LoTESequenceNumber` you have accepted, and refuse a lower one. Numbers can skip.
8. Use the signed payload. An authority is trusted now only if its `ServiceStatus` ends in `/trusted`; for an older
   signature, look at what its status was then, in `ServiceHistory`.

```bash
python -m trustlist.verify --base-url https://trust.utopia-world.dev/v1/latest
```

## Changing the list

Put the certificate in `certs/cawg-identity/<entity>/` and add `entries/cawg-identity/<entity>.yaml`, like
[`utopia-ca.yaml`](entries/cawg-identity/utopia-ca.yaml). Open a pull request; merging it publishes.

To stop trusting an authority, **add** an `untrusted` status under its `status_history`. Never delete an entry or change
its past: older signatures are judged by it, and validation refuses. A `since` in the future is refused too, because
the last status applies as soon as it is published.

## Running it here

```bash
python3 -m venv .venv && .venv/bin/pip install -r requirements.txt
```

```bash
.venv/bin/python -m pytest -q
```

```bash
.venv/bin/python -m trustlist.build --out dist --sequence 1 && .venv/bin/python -m trustlist.validate --dist dist
```

## First publish

Each of these makes something in Google Cloud, at Cloudflare or on GitHub, and none has been done. The workflows do
nothing until step 5.

1. **Key, bucket, access.** `terraform -chdir=infra init`, then `plan` and `apply`. It makes an HSM key (which can never
   be deleted, only its versions), a private bucket, two service accounts, and access for this repo's `main` branch
   only. It also turns on the audit log for KMS in the whole project, which the other services share. The state file
   stays on the computer that ran it: keep it. Not tried: whether the organization's rule on who may be in a policy also
   refuses GitHub's identity. If it does, that rule needs an exception.
2. **Signer's certificate.** `python tools/devcert.py --key-version "$(terraform -chdir=infra output -raw kms_key_version)"`
   writes `pki/utopia-trust-list-signer.pem`. Commit it. It lasts a year, and publishing stops 30 days before it ends.
3. **Server.** `deploy/trust-list/deploy.sh`, then at Cloudflare a `trust` CNAME to `ghs.googlehosted.com`, DNS only.
4. **GitHub environment** `trust-list`, limited to `main`. Without required reviewers, or the daily re-issue waits for one.
5. **GitHub variables**, from `terraform -chdir=infra output`:

   | Variable | Output |
   |---|---|
   | `TRUST_LIST_BASE_URL` | `public_base_url` |
   | `TRUST_LIST_BUCKET` | `bucket` |
   | `TRUST_LIST_KMS_KEY_VERSION` | `kms_key_version` |
   | `TRUST_LIST_WORKLOAD_IDENTITY_PROVIDER` | `workload_identity_provider` |
   | `TRUST_LIST_SIGNER_SERVICE_ACCOUNT` | `signer_service_account` |
   | `TRUST_LIST_PUBLISHER_SERVICE_ACCOUNT` | `publisher_service_account` |

6. **Publish.** Run "Trust list: sign and publish" on `main`, then "Trust list: monitor".
7. **Use it.** Show the signer's fingerprint on the landing page, and set `trust.utopia-world.dev` live in
   `site/src/sites.ts`. Pin the signer in the Utopia Verifier (`src/trustlist.ts` in `utopia-verifier`).

After that, each issue lasts 30 days. A daily run makes a new one when fewer than 10 are left, and a check every 6 hours
opens a GitHub issue if the published list is unhealthy.
