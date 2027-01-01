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
| Secrets | Secret Manager for PEM keys and the Resend API key. The list-signing key and the C2PA root's key stay on the operator's computer, in `pki/private/` (ignored by git), with a backup |
| Email | Resend, sending from `utopia-world.dev` |
| Local | The same images through `docker compose`, with `*.utopia.test` names and a local CA in front |

## Services

Checked against DNS and Cloud Run on 24 Dec 2026; `delegate`, `film-registry` and `no-ai` answered on 26 Dec, and `agent` on 1 Jan 2027. Hosts are under `utopia-world.dev`; repos are in `Cognitive-Proof`
unless marked local. When a service goes live or moves, change this table and `site/src/sites.ts` together.

### Live

| Host | Service | Repo | Phase |
|---|---|---|---|
| `utopia-world.dev` | Landing page and directory | `utopia-world` (`site/`) | 1 |
| `ca` | Utopia Certificate Authority | `ca-example-cawg` | 1 |
| `trust` | Utopia's trust lists: CAWG identity and C2PA claim signing | `utopia-world` (`trust-list/`, `services/trust-list/`) | 1 |
| `performers-registry` | Utopia Performers Registry (TRQP) | `performers-registry-trqp` | 2 |
| `verify` | Utopia Verifier: the page (phase 5), and the credential check that Utopia ID, the hospital and the store call | `utopia-verifier`, `credential-verifying-service` | 2, 4, 5 |
| `autra` | AUTRA, the performers' guild: membership cards | `AUTRA-guild` | 2 |
| `dmv` | Utopia Ministry of Transportation: mobile driving licences | `utopia-dmv` | 3 |
| `citizens` | Utopia Citizenship Office: Citizen Cards | `utopia-citizenship` | 4 |
| `citizenship-registry` | Utopia Citizenship Registry (TRQP) | `citizenship-registry-trqp` | 4 |
| `id` | Utopia ID: login with a Citizen Card | `utopia-id` | 4 |
| `hospital` | Utopia Hospital: lab results | `utopia-hospital` | 4 |
| `health-registry` | Utopia Health Registry (TRQP) | `health-registry-trqp` | 4 |
| `store` | Utopia Health Food Store | `utopia-health-store` | 4 |
| `lookup` | Utopia Lookup: manifests, watermarks and excerpts | `c2pa-soft-binding-server`, `utopia-world` (`services/lookup/`) | 5 |
| `type-o` | Type-O, a text editor that signs | `utopia-type-o` | 5 |
| `pixelpusher` | PixelPusher, an image editor that signs | `utopia-pixelpusher` | 5 |
| `newspaper` | Utopia Newspaper | `utopia-newspaper` | 5 |
| `consent` | Utopia Consent: more complicated consent relationships in one photo | `utopia-consent` | 5 |
| `no-ai` | Utopia No-AI Registry: backs a person's declaration that an image was made without AI | `utopia-no-ai` | 5 |
| `film-registry` | Utopia Film Registry | `utopia-film-registry` | 5 |
| `delegate` | Utopia Delegation Service: lets an agent sign for a person | `utopia-delegate` | 6 |
| `agent` | Utopia Agent: acts on websites for the person who connects their wallet. Runs on an M1 Mac behind Cloudflare, not on Cloud Run | `utopia-agent` (private) | 6 |

### Not live: no DNS record

| Host | Service | Repo | State |
|---|---|---|---|
| `mediator` | Utopia Mediator, for wallets that can't be reached directly | `didcomm-mediator` | not deployed here |
| `issuer` | Utopia Credential Issuer | `credential-signing-service` (local, no remote) | not deployed here |
| `music-registry` | Utopia Music Registry (TRQP) | none yet | planned |
| not chosen | Utopia Movie Rental: checks a renter's age with the Ministry's driving licence (mDoc) | none yet | planned |

### Moving in to a live host

| Host | What | Repo | State |
|---|---|---|---|
| `verify` | The Utopia Verifier's page: paste a text or choose a file, see who signed it and whether its consents stand. The credential checks that other services call answer at the same address | `utopia-verifier`, `credential-verifying-service` | live |

### Used by the services, not hosted

- `utopia-didcomm-kit`: what the phase 4 services share for wallet exchanges and status lists
- `did-com-o-tron`: asks wallets for CAWG identity and consent signatures (CAWG Sign-off)
- `consent-a-tron`: the consent credential's format, contracts and verifier
- `didcomm-tauri-wallet` (Open Wallet Tauri): the desktop wallet
- `owt-interop` (local, no remote): runs that wallet against other projects, by hand

## Four lists, four jobs

The governance proposal (19 Dec 2026) needs one signed list. The certificate world needs two, because CAWG identity and C2PA claim signing answer different questions. Delegated signing needs a fourth, for issuers that are trusted by DID.

| List | What it names | Who reads it | When |
|---|---|---|---|
| **CAWG identity trust list** | Root CA certificates whose leaves may sign `cawg.x509.cose` identity assertions | Validators checking an X.509 identity assertion | Phase 1 |
| **C2PA claim-signing trust list** | Root CA certificates whose leaves may sign C2PA claims | Validators checking which app or service made a manifest | Phase 1 |
| **Trusted registry list** (proposal §6) | Governance authorities and their TRQP endpoints, bound to the credential namespaces they answer for | Validators checking whether a VC issuer was authorized | Phase 2 |
| **Identity aggregator trust list** | Services whose identity claims aggregation (ICA) credentials are trusted, by DID and public key | Validators checking an ICA identity assertion | [Phase 6](#the-aggregator-trust-list) |

A list doesn't issue certificates. Utopia still needs a root CA, and the trust list is how validators learn to trust it. `ca-example-cawg` already makes a root on first start; Phase 1 gives it a proper Utopia root and publishes that root on the list.

Utopia publishes **its own lists**, with Utopia as the scheme operator, signed by its own key. It does not use the Cognitive Proof dev list. That keeps the world self-contained and rehearses the proposal's requirement that a trust list has its own anchor and update mechanism.

All four can come from the same pipeline, `trust-list/`, under the same signer. It builds and signs ETSI TS 119 602 lists (JAdES JWS) with append-only status history. The trusted registry list shares the signer, the bucket and the publish command, but has a format of its own (see [Phase 2](#the-trusted-registry-list)), because ETSI's is built around certificates. The aggregator list keeps ETSI's format, which also has fields for DIDs and public keys.

### Signing the lists: locally, for now

Decided 24 Dec 2026, to make development easier. A trust list is a signed list of certificates, so: **sign it on the operator's computer and upload the files to a Cloud Storage bucket.** No Cloud KMS, no publishing from CI, no daily re-issue.

- **Key:** a P-384 key in `pki/private/trust-list/`, with a backup. Its self-signed certificate is committed as `pki/utopia-trust-list-signer.pem`, and validators pin that.
- **Publishing:** one command that builds, validates, signs, verifies and uploads.
- **Bucket:** it stays private, because the organization forbids public buckets. The small read-only server already written (`services/trust-list`) serves it at `trust.utopia-world.dev`.
- **Expiry:** each issue lasts 180 days instead of 30, since nothing re-issues it automatically. Publish again before then (the second, of 31 Dec 2026, runs out on 30 June 2027), or validators refuse the list.
- **Unchanged:** the list format, the file names and the checks validators make. Moving to KMS later means a new signer certificate to pin, and nothing else for validators.

The cost: whoever has that computer or its backup can sign a list, and there is no audit log of signings. That is acceptable for a test world only.

### C2PA certificates for Utopia's services

The list names one root, not each service, so adding a service doesn't change the list.

- **Root:** a new "Utopia C2PA Root CA G1", separate from the CAWG identity root, so a certificate anyone can get by email never chains to a root trusted for claim signing. Its key stays local, like the list signer's.
- **Leaves:** one key and certificate per service that signs manifests: Type-O, PixelPusher, the Newspaper, Consent, the Film Registry and the No-AI Registry. Each has the C2PA claim-signing EKU (`1.3.6.1.4.1.62558.2.1`). A script issues them; only Utopia's own services get one.
- **Not included:** services that only sign credentials, such as the hospital, the DMV and AUTRA.
- **Revocation:** none for a single service yet. C2PA uses OCSP, not CRLs, and Utopia runs no OCSP responder. Until it does, the only remedy is to distrust the root.
- **Expiry:** a signature without a trusted time stamp stops validating when its certificate expires. Use a time-stamping authority from C2PA's own list rather than run one.

## Phase 1: anyone can get a Utopia certificate

The goal: a person or service enrolls at `ca.utopia-world.dev`, gets an X.509 certificate in their wallet, signs a CAWG identity assertion with it, and a validator that loads the Utopia trust list accepts it.

### Hosts

| Host | Service | Repo |
|---|---|---|
| `utopia-world.dev` | Landing page: what Utopia is, links to every service, the trust list URLs and root fingerprints | this repo (`site/`) |
| `ca.utopia-world.dev` | Utopia Certificate Authority: web and wallet enrollment over DIDComm, CRL, transparency list. `did:web:ca.utopia-world.dev` | `ca-example-cawg` |
| `trust.utopia-world.dev` | Signed CAWG identity and C2PA claim-signing trust lists (`.json`, `.jws`, `.pem`) and the list signer's certificate | this repo (`trust-list/`, `services/trust-list/`) |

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
5. **Publish Utopia's trust lists** at `trust.utopia-world.dev`, signed locally (see [Signing the lists](#signing-the-lists-locally-for-now)):
   - Done: Utopia's copy of the `trust-list-c2pa` pipeline, signing with a local key; the C2PA root; both lists; the publish command; and the script that certifies services. Both lists published 24 Dec 2026, and the signer's fingerprint is on the landing page.
   - Done: the monitor is on.
   - Done: all five services that sign manifests are live with their own C2PA certificates.
   - Done: the Newspaper's publisher has a Utopia CA certificate, and the Newspaper uses the Utopia CAWG root, so its new photos can be Trusted once a contributor signs with a Utopia CA wallet. Not yet tried on the live site.
   - Move the services to a time-stamping authority on C2PA's list. Type-O, PixelPusher and the Newspaper use `timestamp.digicert.com`, whose stamps validators report as untrusted, and Consent, the Film Registry and the No-AI Registry don't time-stamp at all, so their signatures stop being trusted when their certificates end (from 24 December 2027).
   - Done: the Utopia Verifier reads both lists, live since 31 Dec 2026. A signer on Utopia's list shows as "Verified in Utopia", distinct from "Verified" for one on C2PA's own list. An authority taken off a list stops counting for files signed earlier too: the page doesn't read a list's history.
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

**Live:** the Utopia Performers Registry (`performers-registry`), which authorizes AUTRA to issue its membership card (see `docs/autra-verification.md`). Also live, for phase 4: the citizenship and health registries. Planned: a music registry. (The Utopia Film
Registry is not a TRQP registry but a register of films: see phase 5.)

### The trusted registry list

A third signed list, after Phase 1's two. It says which registry governs each credential type, and where that registry answers. It doesn't name issuers: those are the registry's to grant and withdraw, so the list rarely changes. The Utopia Verifier page still has the same facts in its code.

A small JSON payload, signed as the other lists are:

| Field | |
|---|---|
| `type` | `UtopiaTrustedRegistryList`. Verifiers must check it, because the lists share a signer |
| `sequence`, `issued`, `nextUpdate` | as on the other lists: refuse an older or expired one |
| `registries[]` | `authority` (DID), `name`, `endpoint` (TRQP) |
| `registries[].recognizedFor[]` | `action`, `resource` (the exact credential type, never a domain), `since`, and `until` once it ends |

- One registry at a time for each action and resource.
- Nothing is deleted: a role that ends gets an `until`, so older credentials can still be judged.
- Only Utopia's own registries. The first version holds the performers, citizenship and health registries, for the three credential types in use, all since 1 December 2026: one date before any of them, so no card falls outside it.
- Built in `trust-list/`, signed by the same signer, as `UTOPIA-TRUSTED-REGISTRY-LIST`. Published 31 Dec 2026. `credential-verifying-service` reads it, live at `verify.utopia-world.dev` since 31 Dec 2026 (branch `registry-list`).
- Gaps, accepted for now: TRQP answers are protected by HTTPS only, not signed, and the registries' `did:web` documents aren't served.

`credential-verifying-service` reads the list instead of its config, then runs the full §9 procedure. The first scenario is `cawg-test-net`'s milestone: authorize → verify → withdraw → verify again, including issuance before and after the withdrawal.

### Consent moves to Utopia

Decided 24 Dec 2026: consents in Utopia are governed by Utopia's own registry, not Cognitive Proof's (`registry.cognitive-proof.com`).

Utopia Consent's own consents don't change. Each person signs for themself, so no registry has to authorize an issuer, and withdrawals are in the record at `consent.utopia-world.dev`. What moves is the other kind, a consent credential issued under a governance framework:

1. **Registry:** the Utopia Performers Registry governs `https://performers-registry.utopia-world.dev/credentials/LikenessConsent/v1`, which it already lists as a permission to ask for. Add `publish-status` for it beside `issue`: the Verifier asks about both.
2. **Issuer:** AUTRA, the performers' guild (decided 24 Dec 2026). The registry grants `did:web:autra.utopia-world.dev` both actions. AUTRA doesn't issue this credential yet: it needs to issue it to a member's wallet, let the member withdraw it, and publish the withdrawals.
3. **Credential:** `LikenessConsentCredential`, in place of `ExampleGuildLikenessConsentCredential` (see [Consent types](#consent-types)). The Performers Registry defines it and publishes its context and schema, so another guild could issue it too. It names the registry as its `governanceFramework`, and a status list at `autra.utopia-world.dev`.
4. **Utopia Verifier:** trust the Performers Registry for consents, ask it by the resource above (today it asks by the credential's type name), and read AUTRA's status list. Then drop `registry.cognitive-proof.com` and `consent.cognitive-proof.com`, their two proxy paths, and remake the guild example and test fixture.

Cognitive Proof's registry and consent site keep running for `consent-a-tron`. The Utopia Verifier will no longer be able to confirm a consent issued under them.

### Consent types

A credential's `type` is a list, so one credential is both a consent in general and a particular kind of consent. Each level adds to the one before:

| Type | Defined by | Adds |
|---|---|---|
| `VerifiableCredential` | W3C | issuer, dates, proof |
| `CawgConsentCredential` | CAWG | who consents, to whom, for which asset, how it is withdrawn |
| `LikenessConsentCredential` | Utopia Performers Registry | the terms for a performer's likeness: permitted uses, AI training, digital replicas |

Rules for every consent type:

- **List every level** in `type`. W3C types don't inherit, so a verifier that knows only the base type must find it there.
- **Check every level.** A type's schema includes its parent's through `allOf`, as the Example Guild's does in `consent-a-tron`. Naming a type proves nothing until its schema passes.
- **Only add or tighten.** A type may require more or allow less than its parent, never loosen it or change what a term means.
- **Say when a type is unknown.** A verifier that knows only the base reports a consent with further terms it doesn't understand, because those may be restrictions.
- **Authorize the particular type.** The registry grants AUTRA `LikenessConsent/v1`, not consents in general.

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

## Phase 5: provenance and consent

Apps that sign what people make with C2PA manifests and CAWG identity, and services that trace a copy back to where it
came from.

- **Utopia Lookup** (`lookup`) stores each manifest, its signed original, and the text's watermark and excerpt
  fingerprints. Anyone can look up a copied text.
- **Type-O** (`type-o`) and **PixelPusher** (`pixelpusher`) sign text and images. A wallet with a Utopia certificate can
  add its CAWG identity. **Utopia Newspaper** (`newspaper`) publishes contributors' work, with their consent, under its
  own manifest.
- **Utopia Consent** (`consent`) is there to show the more complicated consent relationships: several people in one
  photo, rights holders as well as the people pictured, a different contract for each purpose, and consent that is
  declined or withdrawn later. It asks each person for their consent, and each signs with their own wallet, using a
  CAWG certificate, a Citizen Card or a mobile document. The finished photo carries every consent (`cawg.consent`) and a
  link to a public record (`cawg.registry`), which names nobody and says whether each consent still stands. Live since
  24 Dec 2026. Left: a full signing with real wallets on the live site.
- **Utopia Film Registry** (`film-registry`) gives a film a permanent URL for the `cawg.registry` assertion in its
  encodes. Sign-in is with Utopia ID. Live since
  24 Dec 2026. Left: registering a film and signing a video with a real wallet on the live site.
- **Utopia No-AI Registry** (`no-ai`) is for images without provenance. Someone signs in with Utopia ID and declares that
  no generative AI was used to make or edit an image. The registry checks what the file says about itself (Content
  Credentials, metadata, whether this image was revoked before), then backs them with a credential: a VC-JWT that names
  the person, the image's hash and the checks. It goes into the image in a `dev.utopia-world.no-ai` assertion, with a
  `cawg.registry` link to its public record, and the person's wallet signs over both. Staff can revoke it at `/admin`,
  through a Bitstring Status List. The registry doesn't analyse the picture, and the credential says so. Live since
  25 Dec 2026. Left: trying it with a real wallet on the live site, and the Utopia Verifier showing the declaration and whether it was revoked.
- **Utopia Verifier** (`verify`, repo `utopia-verifier`) shows all of it for a text or a media file: who signed it,
  whether it changed, its consents, whether they were withdrawn, and what the trust registries say. Decided 24 Dec 2026:
  the page takes over `verify.utopia-world.dev`. Utopia ID, the hospital and the store already call that host for
  credential checks (`POST /verify`, with `GET /credential-types` and `GET /health`, from
  `credential-verifying-service`), so those paths must keep answering when the page moves in. An API for checking texts
  and media, for other services to use, may come later. Live since 27 Dec 2026: `deploy/verify` puts a small server in
  front that has the page and passes every other path to the credential checks as before. The page asks
  the lookup service straight from the browser, so each visitor has their own limit there (100 requests in 15 minutes).

## Phase 6: an agent signs for a person

Planned and started 25 Dec 2026. The aggregator and the delegation page are live at `delegate.utopia-world.dev`, checked
26 Dec 2026; the example agent runs from the command line. All are in
[`utopia-delegate`](https://github.com/Cognitive-Proof/utopia-delegate). Left: a full delegation on the live site with a
real wallet, and the parts marked "still to do" below. The rest comes after what's left of phase 5: signing with real
wallets on the live sites.

The goal: Alice lets an AI agent sign for her, for a few days and in one role. The file says so, and the Verifier shows
"Alice, via Example Editing Agent (AI)". It tries out Route A of the delegated signing proposal
([cawg-certificate-policy PR 15](https://github.com/decentralized-identity/cawg-certificate-policy/pull/15)), a draft
that CAWG hasn't adopted. In that route an aggregator checks the permission (a ZCAP, signed by Alice) and issues an
identity claims aggregation (ICA) credential with the proof inside.

### How Alice delegates

Decided 25 Dec 2026: the ZCAP is signed by a temporary key, made in the browser for that one permission and then thrown
away. The ZCAP can still be checked afterwards, because its `did:key` contains the public key. So there is no key to
store, back up or recover.

1. Alice opens the delegation page and chooses the agent, the role and the end date.
2. The page sends her to Utopia ID, where she presents her Citizen Card from her wallet. Utopia ID checks it, and tells the
   aggregator the name on it and an ID for her that only the aggregator gets.
3. When she approves, the page makes a non-exportable Ed25519 key, in memory only.
4. That key signs the ZCAP, and then the aggregator's challenge with the ZCAP's ID, which links the new `did:key` to Alice.
5. Once the aggregator confirms that it has both, the page drops the key. If she closes the page earlier, she starts
   again.

To see or revoke her permissions, or to renew one, she presents her card again. Utopia ID asks for it every time.

Decided 25 Dec 2026: the card goes through Utopia ID, not straight to the aggregator. The aggregator then needs no wallet
messaging and never sees the card, and it knows Alice even when she has a new wallet. In return it has to trust Utopia ID,
and the card itself doesn't sign the permission. The [wallet route](#delegating-from-the-wallet) changes both.

### What to build

1. **Aggregator.** Live. Issues ICA credentials, signed with COSE and an Ed25519 key, because c2pa-rs
   accepts no other key type for them. It signs Alice in with Utopia ID, links each temporary DID to her, and keeps that
   link until 30 days after the permission ends: without it, it can't issue credentials for the agent.
   [Phase 6c](#phase-6c-agentic-communication) would keep a separate record for longer, if she opts in. It is
   registered in Utopia ID's `config/clients.json`. Social login can come later.
2. **Delegation page.** Live. Part of the aggregator's site. It shows the agent, the role and the end date, says what will
   be public in the file, signs the ZCAP, and lists and revokes permissions. It allows no framing and no third-party
   scripts. Open Wallet Tauri only presents the card to Utopia ID, so it doesn't need to change.
3. **Agent.** A small client with its own `did:key` that signs an invocation for each file: built, in `utopia-delegate`.
   Still to do: the Newspaper has to accept ICA identities as well as X.509 ones. The agent submits the work in
   [Phase 6b](#phase-6b-web-bot-auth).
4. **Revocation.** Live. A Bitstring Status List for ZCAPs, which the aggregator hosts, and updates when Alice revokes a
   permission after presenting her card.
5. **Verifier page.** Live: it checks the delegation as well as the ICA credential, and shows both parties. c2pa-rs ignores
   delegations, so without this nobody sees that an agent signed. The code to check one is in `utopia-delegate`. For now the
   aggregator's DID is written in the page. Still to do: it reads the aggregator list and passes the trusted DIDs to c2pa-rs (`trusted_ica_issuers`). That setting is only a list of DIDs,
   so the page checks the key and the dates itself.
6. **Aggregator trust list.** Still to do. Names the aggregator as a trusted issuer: see [below](#the-aggregator-trust-list).
7. **Time stamps.** The identity signature needs a trusted time stamp, so that a file stays valid after the permission
   ends. The aggregator issues nothing without one. Which authority it uses depends on the time-stamping move in phase 1, step 5.

### Delegating from the wallet

Live in Utopia ID, the aggregator and the Verifier page since 27 Dec 2026; the wallet is built, not released: the
[ZCAP form of `delegate`](https://github.com/Cognitive-Proof/did-com-o-tron/blob/main/docs/protocols/cawg-zcap-delegation-1.0.md)
in CAWG Sign-off 1.0, draft revision 3. Alice gives, sees and revokes permissions in her wallet. The aggregator still issues
the credential for each file and checks revocation. The web page stays, for wallets that can't do this and for a lost
wallet.

- **Why.** Alice no longer depends on the aggregator's own page to show what she signs. Her card's key signs the grant too, so
  the aggregator has evidence that she approved.
- **Her name.** She chooses for each permission whether files say it. If they do, her card's key signs the permission. If
  not, a key made for this permission does, and the wallet then deletes it. The credential's identity then has the type
  `dev.utopia-world.pseudonym` and no name, and the Verifier shows "someone who isn't named". Either way, the aggregator
  knows who she is, and files under one permission can be linked.
- **Linking, once.** The card shows only a name, so Alice signs in through Utopia ID once with the same card. That links the
  card's key to the ID the aggregator already has for her. The agent can't use a permission until then.
- **Revocation.** The status list is signed by a DID of its own, `did:web:delegate.utopia-world.dev:status`, which can do
  nothing else. The Verifier requires that DID to be on the aggregator's host.
- **Cards only.** The aggregator takes Citizen Cards. The wallet can also answer with a CAWG certificate, for services that
  take one.

Revision 3 also changes what a permission says. Those given before 27 Dec 2026 stopped working, and the Verifier's new
version doesn't accept files signed under them.

Checked on the live site: a wallet connects, verifies who asks, and declines. Draft revision 3 is
also live in the certificate authority and Utopia Consent. Left: releasing the **wallet**, and a full permission with a real Citizen Card.

### The aggregator trust list

Decided 25 Dec 2026: a fourth signed list, the **Utopia Identity Aggregator Trust List**, names the services whose ICA
credentials Utopia trusts. The Identity Assertion specification tells validators to keep such a list, but CAWG hasn't
said who belongs on one, so this is Utopia's own. It has one entry at first:

| Field | |
|---|---|
| Name | Utopia Delegation Service (TEST) |
| DID | a `did:web` on the service's own host, e.g. `did:web:delegate.utopia-world.dev`. In ETSI's `OtherIds` |
| Public key | its Ed25519 key, so that a changed DID document is noticed. In ETSI's `PublicKeyValues` |
| Status | trusted or untrusted, with dates, as on the other lists |

- **Not on the CAWG identity list.** That one names root certificates, and its readers expect a certificate in every
  entry. The service isn't a certificate authority, and ICA issuers are trusted by DID.
- **Not a registry.** The trusted registry list says which registry to ask about an issuer. This list names the issuer
  itself, so no registry has to authorize the aggregator. Reconsider that if there are several aggregators.
- **What a listing means.** Utopia trusts the service to identify people and check permissions. It vouches for no agent.
- **Pipeline.** `trust-list/` accepts only certificates today: the entry format, build, validation and checks of older
  versions need to take a DID and a key. The signer, bucket, server and publish command stay the same.
- **Removal.** Mark the entry untrusted from a date, and never delete it. Files with a trusted time stamp from before
  then are judged by its status at that time. Someone has to sign and publish the change by hand, so it isn't immediate.

### The scenario

Delegate → the agent signs → verify → revoke → the agent is refused → the first file still verifies. It must also fail
for a role Alice didn't grant, an expired permission, another agent's key, and an invocation copied to another file.
Someone else's card must not show or revoke Alice's permissions. An aggregator that isn't on the list, or whose key isn't
the listed one, must not be trusted. Once it is marked untrusted, its new files must not be trusted either, while those
time-stamped earlier still are.

### Limits and open points

- **Identity type.** Decided 25 Dec 2026: treat the Citizen Card as an identity document that Utopia has verified. The
  ICA credential uses `cawg.document_verification`, with the Citizenship Office as the provider and the name exactly as
  on the card. Citizenship is really self-declared, which is fine here because nothing outside Utopia trusts it.
- **The aggregator and Utopia ID are trusted more.** The aggregator alone says that a temporary key was Alice's, and it
  takes Utopia ID's word for who she is. If either is compromised, someone else could delegate in her name. The
  [wallet route](#delegating-from-the-wallet) gives the aggregator her card's signature as evidence, but validators don't see
  it, so they still have to trust the aggregator.
- **Whoever can present her card can delegate or revoke.** Tell Alice each time. The wallet route can send a notice for each
  file signed; how to tell her about a new permission is still to decide.
- **Renewal.** The proposal limits an AI agent's permission to 7 days, so a longer one needs Alice again each week.
- **Older validators** accept the file but show Alice without the agent.
- **Route B waits.** In that route no aggregator takes part. It uses a reusable credential for a lasting DID, which
  temporary keys don't fit, and depends on CAWG's work on W3C credentials
  ([PR 252](https://github.com/decentralized-identity/cawg-identity-assertion/pull/252) and
  [PR 303](https://github.com/decentralized-identity/cawg-identity-assertion/pull/303)). PR 303 also asks whether ICA
  should be deprecated, so keep the ZCAP code separate from the ICA code.
- **An earlier design exists.** `did-com-o-tron` already has delegation with X.509, where the agent signs as itself and
  the permission sits in a `cawg.delegation` assertion. This phase doesn't replace it.

## Phase 6b: Web Bot Auth

Planned. The Example Editing Agent sends a photograph it signed for Alice to the Utopia Newspaper. The Newspaper
uses [Web Bot Auth](https://datatracker.ietf.org/doc/draft-ietf-webbotauth-httpsig-protocol/) to check who sent the
request. It checks Alice's delegation separately to see what she let that agent sign. Publication still needs consent.

### First submission

1. **Example Editing Agent** (`utopia-delegate`). Give the command-line agent a separate HTTP signing key and
   publish its public key in a Web Bot Auth key directory. Sign each submission, covering the method, destination,
   agent identity and a digest of the upload. Include a short expiry and a fresh nonce. Record which draft revision
   the two services implement.
2. **Newspaper** (`utopia-newspaper`). For the first agent, configure the directory URL and expected HTTP public
   key alongside the agent's Phase 6 `did:key`. Verify the request signature and upload digest, reject expired or
   replayed requests, and check that the agent in the signed invocation matches that configured DID.
3. **Editorial review.** Show the request authentication, Alice's delegation and the file's CAWG and C2PA checks
   separately. Check the role, dates and revocation status for new submissions. Keep the HTTP signature out of the
   file so it can still be verified after the request expires.

### What to test

Accept a valid submission for review. Reject a missing signature, a changed upload, a replay and a request signed
by a different agent using Alice's grant. Then have Alice revoke the grant. The same agent can still authenticate,
but the Newspaper refuses a fresh submission. The earlier time-stamped file still verifies.

## Phase 6c: Agentic communication

Planned for after Phase 6b. Alice lets LibreChat sign a photograph for her. Later, a reader of the Newspaper
wants to reproduce it. The reader can ask Alice through the Delegation Service without learning her email address
or wallet DID. If Alice signed under a pseudonym, the service keeps her name private too.

Three parts, which don't depend on each other's rules:

1. **Private contact.** Questions from an agent to its person, then from readers about a file. The answers are conversation.
2. **Approvals.** An agent meets a decision that isn't its to make, brings it to its person, and carries on with a signed
   answer. The film below is the first example. A hotel booking or a submission to a newspaper would work the same way.
3. **Rights and consent.** A licence to reproduce a photograph, or to train AI on it, as signed terms with
   [Utopia's consent types](#consent-types): which file, who, which uses, how long, where, credit and withdrawal. A reader's
   question can lead to one, but a reply in text never is one.

### Start with the agent

1. Alice opts in to questions from LibreChat for one wallet grant. The service keeps the link between the grant
   and her existing DIDComm connection private. Browser-only grants have no such connection.
2. LibreChat authenticates to the service and proves it controls the agent key named in the grant. It asks whether
   it may submit the edited photograph to the Newspaper. The service checks the grant and sends the question to
   Alice's wallet over DIDComm, queuing it if she's offline.
3. Alice can reply, decline or block further questions. The service returns her answer under a request ID.
   A reply leaves the editing grant unchanged. If submission needs another permission, request it separately.
4. LibreChat's questions stop when the grant expires, or when Alice revokes it or opts out.

### Approve what the agent wants to do

Decided 29 Dec 2026, as the main example for an agent's contact with its person. Alice asks her agent, in LibreChat, to
reserve an R-rated film, which she will pick up at the rental store. The store needs two things from her: her agreement to
its terms, and proof that she is 18 or over. It gets them separately. The formats are those of `docs/phase-4-contracts.md`.

1. The agent goes to the store over HTTPS and identifies itself with [Web Bot Auth](#phase-6b-web-bot-auth). It asks for a
   film. The minimum age, the pickup and what is available are the store's to say, not the agent's.
2. The store puts its terms in a verifiable credential of a type for that purpose, `FilmReservationTermsCredential`: the
   agent, the film, the age, the pickup, where to withdraw, and an end 10 minutes later. It gives the agent an invitation for
   the wallet, signed with the store's key and naming the agent.
3. The agent sends that to Alice's wallet through the Delegation Service, as an approval request, which is a message type of
   its own. It is a DIDComm v2 message encrypted to the wallet.
4. The wallet checks the store's signature on the invitation before it connects. It then takes the terms, which must come from
   the same store, and shows Alice the store, the agent and every term.
5. If she agrees, she **countersigns**: the wallet signs a statement that she accepts exactly those terms. That is the
   agreement, and it governs the terms.
6. The store asks for the date of birth on her Citizen Card, signed with **the same key**. The verifier checks the card. The
   store checks the age and discards the presentation, which was only for verification.
7. The agent can reserve that film, once, before the request ends. The store sends Alice a signed receipt, with the code to
   show at the counter.

- **The agreement stands by itself.** It carries the store's signature and Alice's, so anyone can check who agreed to what,
  with which agent, without the store's records. It has no date of birth, so both sides can keep it.
- **Accepting is a statement of its own.** Showing a credential only shows that one holds it. An `AcceptancePresentation`
  says that its holder accepts the terms in it, and the wallet asks for that in a separate way, "Do you agree?". It accepts
  no type of terms that it doesn't know, and signs the very credential it showed.
- **An agreement isn't a reservation.** Alice can agree and then not pass the age check. The receipt says that the store
  checked and reserved. Terms that lead to no reservation are marked in the store's status list.
- **Taking it back.** Decided 29 Dec 2026: her yes stands until it runs out or she withdraws it, up to the pickup. The wallet
  sends a signed withdrawal to the address in the terms. The store can cancel too. Either way the status list says so, and
  whoever checks an agreement checks that list.
- **No permission in advance.** Decided 29 Dec 2026: the agent shows the store none. Her permission to sign photographs has
  nothing to do with films, and the store shouldn't learn of it. Whoever countersigns is the one who agrees. So Alice can use
  this whether or not she signs photographs under a pseudonym.
- **One key, so linkable.** The terms and the card share a key, which is how the store knows it is one person. It is the same
  key at every store, so stores that compare records can recognise her. A key for each store would need the card to prove
  that both are hers.
- **A reply still grants nothing.** The service takes no answer to an approval request, and an answer to a question in
  text never counts as an approval.
- **No payment.** Decided 29 Dec 2026: a reservation moves no money. Alice pays at the store. Payment has rules of its own,
  set by others.
- **The date of birth is shown.** Decided 29 Dec 2026: the store gets the full date, and the wallet says so first. An "18
  or over" claim on the card would reveal less, and should replace it outside a test. Citizenship is self-declared, so the
  example shows that the parts work together, not anybody's real age.
- **Encrypted to the wallet.** Alice's wallet gives the agent a DID for this directly. If it came from the service, the
  service could give its own and read along. Requests are padded, so their length says little.
- **Other terms, the same way.** A licence to reproduce a photograph or to train AI on it would be a credential type of its
  own, countersigned like this. Those belong with [Utopia's consent types](#consent-types), not in the messages here.
- **To build:** a small film store; the context, shape and type of the terms, the receipt and the signed invitation
  published, with a registry that says who may issue them, so that the verifier accepts them and the wallet can say whether
  it knows a store; the "Do you agree?" screen, receipts and withdrawing in the wallet; and a way for LibreChat to send a
  request and wait for the store. The [test repository](https://github.com/Cognitive-Proof/utopia-meatwad) runs the whole
  flow with the real card, DIDComm kit, verifier and registry. Accepting and withdrawing are in the kit, not yet released.

### Let a reader ask about a file

- **Discovery.** Propose a custom `DelegationContactService` entry in the aggregator's DID document at
  `https://delegate.utopia-world.dev/.well-known/did.json`, pointing to `https://delegate.utopia-world.dev/contact`.
  Publish one endpoint for the service. Keep individual wallet addresses out of the DID document and the file.
- **Separate opt-in.** Alice chooses whether to receive third-party requests and which kinds to allow. A reader
  can ask to reproduce the image, request a higher-resolution copy or a commercial licence, report a problem,
  confirm an intended use or seek consent for AI training. Possession of the file or ZCAP gives no contact rights.
- **Its own end date.** Proposed: the opt-in covers the files signed under one grant and lasts a year, unless Alice
  chooses another date. She can renew or end it at any time. An agent's grant may last only 7 days, and readers find the
  photograph long after that, so grant expiry doesn't end reader contact. Nor does revoking the grant, which only stops
  the agent signing: the wallet asks whether to end reader contact too.
- **One opt-in, one ID.** Each opt-in gets a new random ID, for LibreChat's questions too, and every question and reply
  belongs to one opt-in. When that ends, its messages are deleted. Opting in again, perhaps with another wallet, starts
  a new one and brings nothing back. Changing the end date or the kinds keeps the ID.
- **Who is asking.** Proposed: the reader signs in through Utopia ID with a Citizen Card, as Alice does. The service gets
  the name on the card and an ID for the reader that no other service gets. It uses the ID for blocking, rate limits and
  returning the answer. Alice sees the name, marked as self-declared, and the reader is told so before sending.
  Anyone can get a card, so a blocked reader could come back with a new one. Limit the requests for each file and each
  wallet too.
- **Routing.** The Verifier identifies the trusted aggregator from the verified ICA credential, and sends it that
  credential with the question. The service checks its own signature on it, and that the invocation inside names the same
  grant and the same hard binding hash (the `c2pa.hash.data` assertion's, not a hash of the whole file). So it needs no
  list of signed files. All this comes before it looks for an opt-in, and anything malformed is refused like the rest, so
  no error or delay shows whether there is one. It then applies Alice's preferences, filters abuse and applies the limits
  before forwarding a request. Relay replies through the service without passing on wallet identifiers or DIDComm headers.

### Who learns what

Three different promises, which shouldn't be taken for one another:

- **From a reader:** Alice's wallet, address, and name if she signed under a pseudonym. Nor whether she gets questions at all.
- **From her agent:** the same, and what she tells a store. It learns only whether a reservation went through.
- **From the service itself:** the content of approval requests, and nothing more. It has to know which wallet belongs to
  which grants, so it can link Alice's pseudonyms to each other, and see who asks about which file and how often. Short
  retention limits that, but doesn't prevent it. Tell her so when she opts in. Keep these records apart from the others, and
  consider a separate wallet connection for each pseudonym, so that the link isn't there to begin with.

### What the service keeps

Proposed. Today it deletes a grant and its wallet connection 30 days after the grant ends. Contact needs records of its
own:

| Record | Deleted |
|---|---|
| Opt-in: its ID, the grant ID, the wallet connection, the kinds and the end date | when it ends: the end date, opting out, or a new opt-in in its place. LibreChat's also ends with the grant |
| Question not yet delivered | 30 days after it was asked |
| Delivered question | its text and the sender's name once the wallet confirms it has them. The request ID, the sender's ID and the kind stay until the answer, or 30 days after it was asked |
| Approval request, encrypted | once the wallet confirms it has it, or at the end that the agent gives with it: 10 minutes for the film, a day at most. Nothing about it is kept |
| Reply | 30 days after Alice sent it. The sender can keep a copy. It is information, not proof of a permission: that takes countersigned terms |
| Blocked sender: an ID and nothing else | 30 days after the day the last opt-in for that grant ended, not the day a job noticed. A new opt-in before then takes the blocks over |
| DIDComm connection: the service's keys for it and the wallet's DID | when neither the grant's record nor an opt-in needs it |

- **Sooner.** Ending an opt-in deletes its questions and replies at once, at whatever stage. So does blocking a sender, or
  withdrawing a kind, for the messages concerned. A reply the sender hasn't collected by then is lost.
- **Delivery.** The wallet gets a message again until it confirms that it has stored it, so a dropped connection loses nothing.
  Each has an ID, and the wallet takes it once. The confirmation and the deletion are one step, and a message that ends in
  between is gone for both.
- **Not only by a clean-up job.** Check the dates at each use, so a late job never lets a message through.
- **Refused questions** are not kept. Nor are credentials, once checked. Keep message text and IDs out of the logs, and
  let backups expire within 30 days.
- **Tell Alice** that opting in means the service can link her to those files for longer.

### What to test

- **Round trip.** Use a pseudonymous grant and an offline wallet, for an agent and for a reader.
- **No delivery.** A malformed credential, one that was changed or that another issuer signed, a hash that doesn't match,
  a blocked sender, a kind Alice didn't allow or a missing opt-in. Each gets the same receipt as a delivered question, and
  reveals no wallet or availability information.
- **After the grant.** A reader's question still arrives once the grant has expired or been revoked, and after the 30 days.
  An agent's doesn't.
- **Stopping.** Check permission again before delivering a queued question and before returning a reply. Opting out, the
  opt-in's end date and blocking stop both. A question refused before an opt-in isn't delivered after it.
- **Opting in again.** The new opt-in, with the same wallet or another, gets no earlier question or reply.
- **Deletion.** Each record in the table is gone when it should be, and nothing is left of a refused question.
- **Approvals.** The film is reserved once, after Alice accepts the terms and shows a good card with the same key. It isn't
  for somebody under 18, a revoked or copied card, a card and terms of different people, changed or incomplete terms, terms
  that were only shown, a second use, a decline or an expired request. The wallet doesn't connect for an invitation that the
  store didn't sign, or that is for another agent. After a withdrawal the code doesn't work and the agreement checks as no
  longer in force. The service's records never contain the store or the film. The store's never contain the date of birth,
  and nothing at all of a request that led to no reservation.
- **Delivery.** A wallet that disconnects or restarts before it confirms still gets the message, and acts on it once. The
  service's records survive a restart.
- **Silence** never grants permission.

### Still to decide

- Whether a year is the right default, and whether there should be a longest term.
- How the wallet gives the agent the DID to encrypt to: in LibreChat's settings beside the permission link, or in the grant,
  which every signed file makes public.
- Whether 30 days suits messages and blocks, and whether a reply the sender hasn't collected should outlive an opt-out.
- Whether Alice can opt in for one photograph, or leave one out, when a grant covers many. The service would need a list of
  those files, which it doesn't keep now.
- Whether the wallet should use a key for each store, and how the card would then show that both keys are Alice's.
- How the wallet tells a store it can trust from one that merely signs with its own site's key.
- Whether readers without a Citizen Card can ask. Without a sign-in, blocking and limits for each sender don't work.

## What every service repo must provide

| | |
|---|---|
| Dockerfile | Builds in CI and pushes to Artifact Registry |
| Config | Environment variables only; never hard-codes `localhost` or its own origin |
| Keys and anchors | Read from mounted files or secrets, never baked into the image |
| Health | `GET /health` |
| State | Says what it persists and where (`DATA_DIR`) |
