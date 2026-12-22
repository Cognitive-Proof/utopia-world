# Utopia World Plan

Dec 19, 2026 · @Matthew

Utopia World is a fictional country that runs a complete CAWG ecosystem: certificate authorities, trust lists, TRQP registries, credential issuers, verifiers and wallets. Each service lives in its own repo. This repo holds none of their code: it pins which version of each service runs, deploys them under `utopia-world.dev`, and sets up the trust between them so the whole thing works end to end.

Everything in Utopia is for testing. Its roots, lists and credentials must never be trusted outside it.

## Where it runs

| | |
|---|---|
| Domain | `utopia-world.dev` (`.dev` is HSTS-preloaded, so every host is HTTPS only) |
| Google Cloud project | `utopia-world-identity` |
| Services | Cloud Run, one service per container, each with its own subdomain |
| Images | Built by each service's repo, pushed to Artifact Registry in `utopia-world-identity`, pinned by digest here |
| Secrets | Secret Manager for PEM keys and the Resend API key; Cloud KMS (HSM) for the list-signing key |
| Email | Resend, sending from `utopia-world.dev` |
| Local | The same images through `docker compose`, with `*.utopia.test` names and a local CA in front |

## Two lists, two jobs

The governance proposal (19 Dec 2026) and the certificate world each need a signed list, and they aren't the same list.

| List | What it names | Who reads it | When |
|---|---|---|---|
| **CAWG identity trust list** | Root CA certificates whose leaves may sign `cawg.x509.cose` identity assertions | Validators checking an X.509 identity assertion | Phase 1 |
| **Trusted registry list** (proposal §6) | Governance authorities and their TRQP endpoints, bound to the credential namespaces they answer for | Validators checking whether a VC issuer was authorized | Phase 2 |

A list doesn't issue certificates. Utopia still needs a root CA, and the trust list is how validators learn to trust it. `ca-example-cawg` already makes a root on first start; Phase 1 gives it a proper Utopia root and publishes that root on the list.

Utopia publishes **its own lists**, with Utopia as the scheme operator, signed by its own KMS key in `utopia-world-identity`. It does not use the Cognitive Proof dev list. That keeps the world self-contained and rehearses the proposal's requirement that a trust list has its own anchor and update mechanism.

Both lists can come from the same pipeline. `trust-list-c2pa` already builds, signs (KMS HSM, JAdES JWS) and publishes ETSI TS 119 602 lists with append-only status history, and its `config/lists.yaml` already defines a `cawg-identity` list. The trusted registry list would be one more list type there, once its format is settled.

## Phase 1: anyone can get a Utopia certificate

The goal: a person or service enrolls at `ca.utopia-world.dev`, gets an X.509 certificate in their wallet, signs a CAWG identity assertion with it, and a validator that loads the Utopia trust list accepts it.

### Hosts

| Host | Service | Repo |
|---|---|---|
| `utopia-world.dev` | Landing page: what Utopia is, links to every service, the trust list URLs and root fingerprints | this repo (`site/`) |
| `ca.utopia-world.dev` | Utopia Certificate Authority: web and wallet enrollment over DIDComm, CRL, transparency list. `did:web:ca.utopia-world.dev` | `ca-example-cawg` |
| `trust.utopia-world.dev` | Signed CAWG identity trust list (`.json`, `.jws`, `.pem`) and the list signer's certificate | `trust-list-c2pa` pipeline, Utopia config |

### Steps

1. **Utopia root.** Generate a P-256 root, "Utopia Root CA G1", with `keyCertSign` and `cRLSign`, using `tools/make_test_ca.py --keep-key` from `trust-list-c2pa` or a small script here. Store the certificate and key in Secret Manager. The certificate itself is public and gets committed here under `pki/`.
2. **Containerize `ca-example-cawg`.** Add a Dockerfile to that repo: a multi-stage build (web `npm run build`, then `cargo build --release`) into a slim runtime image. The image builds in CI and gets pushed to Artifact Registry.
3. **Deploy the CA on Cloud Run** with:
   - `PUBLIC_ORIGIN=https://ca.utopia-world.dev`
   - `CA_CERT` and `CA_KEY` mounted from Secret Manager
   - `DATA_DIR` on a Cloud Storage volume mount, so `state.json` and the CA's DID keys survive restarts
   - `max-instances=1` and session affinity: state is one file, and each DIDComm invitation runs as a task in memory
   - WebSockets on (Cloud Run supports them) for DIDComm
4. **Send real email through Resend.** `ca-example-cawg` only keeps an outbox today. Port the mailer from consent-a-tron (`crates/demo-common/src/lib.rs`): when `RESEND_API_KEY` is set, it POSTs to `https://api.resend.com/emails` from `EMAIL_FROM` and records the delivery result. In `ca-example-cawg`, when Resend is on, `/outbox` and `/api/outbox` must stop showing message bodies, or anyone could read anyone's code. Keep the full outbox only when no key is set, for local runs. Setup:
   - Add `utopia-world.dev` as a sending domain in Resend and add its DKIM, SPF and return-path records to DNS.
   - Set `EMAIL_FROM` to `Utopia Certificate Authority <ca@utopia-world.dev>`.
   - Create a new Resend API key for Utopia, sending-only and limited to `utopia-world.dev`, rather than reusing consent-a-tron's key, so either one can be revoked without breaking the other. Store it in Secret Manager as `resend-api-key` and mount it as `RESEND_API_KEY`.
5. **Publish Utopia's trust list** at `trust.utopia-world.dev`:
   - Make a Utopia copy of the `trust-list-c2pa` pipeline: `config/lists.yaml` with Utopia as scheme operator and only the `cawg-identity` list (scheme name "Utopia CAWG Identity Trust List"), plus `entries/cawg-identity/utopia-ca.yaml` and the Utopia root under `certs/`.
   - Terraform in `utopia-world-identity`: a KMS HSM signing key, a self-signed list-signer certificate (`tools/devcert.py`), a public bucket served at `trust.utopia-world.dev`, and GitHub OIDC so this repo's CI can publish.
   - Reuse the publish, daily re-issue and monitor workflows as they are.
   - Commit the list-signer certificate to `pki/` and show its fingerprint on the landing page: that pin is how validators trust the list.
6. **DNS and TLS.** Point the hosts at Cloud Run (domain mappings, or a global load balancer with managed certificates if mappings aren't available in the region).
7. **Prove it works.** A scenario script in `scenarios/01-enroll-and-sign/`:
   1. Enroll with `enroll-wallet` and a real mailbox: the code must arrive by email against `ca.utopia-world.dev`, pinning the root fingerprint from the list.
   2. Sign a C2PA manifest with a `cawg.x509.cose` identity assertion (did-com-o-tron).
   3. Fetch and verify the signed trust list, then validate the asset against it: expect it to be trusted.
   4. Revoke the certificate, then validate again: expect it to fail through the CRL.

### Known gaps to decide or accept

- **The root key is online.** For a test world, a root in Secret Manager that issues leaves directly is acceptable. If Utopia should model good practice, add an issuing intermediate and keep the root offline. That needs a small change to `ca-example-cawg` so it serves a chain.
- **Leaves are Ed25519 only.** Check that every validator Utopia uses accepts Ed25519 in `cawg.x509.cose`.

## Phase 2: governance and authorization

This phase follows the 19 Dec 2026 proposal. Utopia has several governing organizations, each with its own TRQP registry at `<name>-registry.utopia-world.dev`. Each one:

- runs a TRQP 2.0 registry with historical authorization records: each registry has its own repo, `Cognitive-Proof/<name>-trqp`, holding its server (on `@cognitiveproof/cawg-trqp` and its admin plugin: time-aware grants, signed access requests, admin page) and its `registry.json`; one Cloud Run service and one Firestore database (MongoDB compatibility) per registry, deployed by `deploy/trqp/deploy.sh <name>`
- publishes immutable JSON-LD contexts and SHACL shapes for its credential types
- authorizes member issuers per credential type

**Live:** the Utopia Performers Registry (`performers-registry`), which authorizes AUTRA to issue its membership card (see `docs/autra-verification.md`). Planned: film and music registries.

The trusted registry list is a second list in Utopia's own pipeline, next to Phase 1's list, under the same signer. Then the verifier (`credential-verifying-service`) runs the full §9 procedure. The first scenario is `cawg-test-net`'s milestone: authorize → verify → withdraw → verify again, including issuance before and after the withdrawal.

## Phase 3: the rest of the world

- Utopia DMV (`utopia-dmv`) issues mDLs over OpenID4VCI.
- The credential issuer (`credential-signing-service`) and status lists (Bitstring Status List) cover individual revocation.
- The DIDComm mediator serves wallets.
- A headless credo-ts wallet runs automated scenarios.
- Desktop and mobile wallets (`macawg-wallet`, `bifold-wallet`) connect from outside.

## Phase 4: citizens, login, health

Decided 22 Dec 2026. **Every wallet exchange in this phase uses DIDComm v2** (as AUTRA does), through the mediator for
wallets that can't be reached directly. Build in this order:

1. **Verifier** (`credential-verifying-service`, `verify.utopia-world.dev`). One place that checks a presentation:
   proof and holder binding, JSON-LD context and SHACL shape, issuer authorization over TRQP at issuance time,
   revocation (Bitstring Status List) and expiry. The login service and the store use it rather than each verifying.
2. **Citizen Card** (Utopia Citizenship Office). A W3C credential like the DMV's licence: name, date of birth, photo,
   citizen number, issue and expiry dates. Selective disclosure, so a holder can show only what's asked (a login needs
   the citizen number, not the photo). Revocable through a status list. Citizenship is self-declared; the card says so.
   A citizenship registry (TRQP) authorizes the office to issue it.
3. **Utopia ID** (`id.utopia-world.dev`). An OpenID Connect provider for the Better Auth apps (each adds the generic
   OAuth plugin; no other code). Its login step is a Citizen Card presentation over DIDComm v2, checked by the
   verifier. Conditions:
   - a proven OpenID Connect library, not our own: PKCE, exact redirect URIs, signed ID tokens, published keys
   - a different subject per app for the same citizen, and only the claims each app's scopes ask for
   - accounts keyed on the citizen number, with the presentation signed by the key the card is bound to (a new
     wallet is not a new person)
   - pending logins kept in the database, not memory, so they survive restarts
   - revocation and expiry checked at every login
4. **Utopia Hospital** (Better Auth, logs in with Utopia ID). A citizen requests tests; each result is its own
   credential (so a holder can show one), bound to the citizen card's holder, with an expiry. The joke: every range is
   the documented **survivable extreme** for a human (body temperature and the like), with sources: accurate, and
   useless. Marked as test data. A health registry (TRQP) authorizes the hospital to issue lab results.
5. **Utopia Health Food Store.** Asks for a lab-result credential, checks it with the verifier (including that the
   hospital was authorized), and recommends what everyone needs anyway: food and water. Shows what it asks for and why;
   keeps nothing. Works without an account.

## What every service repo must provide

| | |
|---|---|
| Dockerfile | Builds in CI and pushes to Artifact Registry |
| Config | Environment variables only; never hard-codes `localhost` or its own origin |
| Keys and anchors | Read from mounted files or secrets, never baked into the image |
| Health | `GET /health` |
| State | Says what it persists and where (`DATA_DIR`) |

## Repo layout

```
PLAN.md
site/                  landing page for utopia-world.dev
pki/                   public certificates: Utopia root, list signer
deploy/
  services.yaml        each service: image digest, host, env, secrets, volumes
  terraform/           project, Artifact Registry, Cloud Run, Secret Manager, KMS, buckets, DNS
trust-list/            Utopia's list pipeline: config, entries, certs (from trust-list-c2pa)
compose/               local docker compose with the same images
scenarios/             end-to-end scripts, run against local or utopia-world.dev
```
