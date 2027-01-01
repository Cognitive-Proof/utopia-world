# Phase 4 contracts

What the Phase 4 services (see [PLAN.md](../PLAN.md)) agree on, so they can be built at the same time. Change this file
before changing a contract. `phase-4-sd-prototype.mjs` is a working issue → disclose → verify example of the format.

## Who owns what

| Piece | Folder (sibling of utopia-world) | Host | Dev port |
|---|---|---|---|
| Verifier v2, and P-256 leaves in the CA | `credential-verifying-service`, `ca-example-cawg` | `verify.` | 4105 |
| DIDComm kit and headless wallet | `utopia-didcomm-kit` | GitHub Packages (private) | |
| Citizenship Office and its registry | `utopia-citizenship`, `citizenship-registry-trqp` | `citizens.`, `citizenship-registry.` | 4101, 4106 |
| Utopia ID | `utopia-id` | `id.` | 4102 |
| Hospital and the health registry | `utopia-hospital`, `health-registry-trqp` | `hospital.`, `health-registry.` | 4103, 4107 |
| Health Food Store | `utopia-health-store` | `store.` | 4104 |

All hosts are under `utopia-world.dev`. Local MongoDB: a container of your own on host port 27000 + the last three
digits of your dev port (citizens 27101).

## Credentials

- **Data model:** W3C VC 2.0 JSON-LD: `https://www.w3.org/ns/credentials/v2` plus the type's own immutable context.
- **Proof:** Data Integrity `ecdsa-sd-2023`, P-256, by the issuer's did:web `#key-1` (Multikey, under `assertionMethod`).
  The wallet holds the base proof and presents a derived one; a base proof is never presented.
- **Always disclosed** (mandatory pointers): `/issuer`, `/validFrom`, `/validUntil`, `/credentialStatus`,
  `/credentialSubject/id`. `@context` and `type` are always shown too. Everything else is the holder's choice.
- **Plain JSON-LD only:** `@context` is exactly the VC 2.0 context, then the type's own. Terms spelled as full IRIs, or
  extra or nested contexts, are refused (`JSONLD_NOT_PLAIN`): they could hide a field such as the expiry.
- **Holder:** `credentialSubject.id` is the holder's Ed25519 `did:key`.
- **Status:** `BitstringStatusListEntry`, purpose `revocation`. Each issuer publishes its own list as a signed
  `BitstringStatusListCredential` (`eddsa-rdfc-2022` or `ecdsa-rdfc-2019`, by a key under its `assertionMethod`), with random indexes. Revocation is one-way.
  The list's `id` equals its URL, on the issuer's own host with no redirects, and it has at least 131,072 entries.
- **Certificate:** the issuer's DID document also lists `#key-1-x509`, a `JsonWebKey` with the same P-256 key and `x5c`
  from the Utopia CA.
- **Shapes:** two SHACL files per type. `full` is what the issuer checks before signing. `presentation` is what the
  verifier applies: it requires only the always-disclosed fields, and constrains the rest when present.

| | Citizen Card | Lab result |
|---|---|---|
| Type | `CitizenCardCredential` | `LabResultCredential` |
| Type id (TRQP resource) | `https://citizens.utopia-world.dev/credentials/CitizenCard/v1` | `https://hospital.utopia-world.dev/credentials/LabResult/v1` |
| Context | `https://citizens.utopia-world.dev/contexts/CitizenCard/v1.jsonld` | `https://hospital.utopia-world.dev/contexts/LabResult/v1.jsonld` |
| Shapes | `/shapes/CitizenCard/v1-full.ttl`, `/shapes/CitizenCard/v1-presentation.ttl` | `/shapes/LabResult/v1-full.ttl`, `/shapes/LabResult/v1-presentation.ttl` |
| Vocabulary | `https://citizens.utopia-world.dev/vocab/` | `https://hospital.utopia-world.dev/vocab/` |
| Issuer | `did:web:citizens.utopia-world.dev` | `did:web:hospital.utopia-world.dev` |
| Authority | `did:web:citizenship-registry.utopia-world.dev` | `did:web:health-registry.utopia-world.dev` |
| Subject | `citizen_number` (`UT-` + 8 digits), `given_name`, `family_name`, `birth_date`, `portrait` (data: URI), `issue_date`, `expiry_date`, `issuing_authority`, `issuing_country` (`UT`), `self_declared` (true) | `test_code`, `test_name`, `low`, `high`, `unit`, `range_kind` (`survivable extreme`), `finding` (`Human`), `source_url`, `collected_at`, `test_data` (true) |
| Lifetime | 5 years | 90 days |

## DIDComm v2

Out-of-band 2.0 invitation → the wallet connects → Issue Credential 2.0 or Present Proof 2.0, with these attachment
formats (JSON), implemented as Credo format services in the kit. The kit's `FORMATS.md` defines them, with the prefix
`cognitive-proof/`. The services still start exchanges with the earlier prefix, `utopia/`, which is all that Bifold and the
desktop wallet know (`formatNames` in the kit):

- `utopia/sd-vc-offer@v1`: `{ "credential": <unsigned, no subject id>, "challenge", "domain" }`
- `utopia/sd-vc-request@v1`: a presentation (below) with no credentials: proves control of the holder DID to be bound
- `utopia/sd-vc@v1`: the signed credential (base proof)
- `utopia/sd-vp-request@v1`: `{ "query": [{ "type": "<type id>", "reveal": ["/credentialSubject/citizen_number"], "reason": "…" }], "challenge", "domain" }`
- `utopia/sd-vp@v1`: a VC 2.0 `VerifiablePresentation` with `holder` = the did:key and derived credentials, proof
  `eddsa-rdfc-2022`, purpose `authentication`, over `challenge` (random, single use, 10 minutes) and `domain`
  (the verifier's host name)

The wallet shows the reason and the fields before it answers, and reveals nothing that wasn't asked for.

To have terms accepted (Phase 6c), the request has one query, with `"accept": true`, the credential's own `"id"` and an empty
`"reveal"`. The answer is a presentation of that whole credential with the second type `AcceptancePresentation`, from the
context `https://utopia-world.dev/contexts/HolderStatement/v1.jsonld`. `WithdrawalPresentation` takes it back. A wallet asks
for acceptance separately from showing a credential. An ordinary presentation accepts nothing. Not released yet.

`domain` is a single string.

### The kit (`@cognitive-proof/didcomm-kit`, TypeScript, a private package on GitHub Packages)

Generalized from AUTRA-guild `lib/credo-mongo.ts`, `lib/issuer.ts` and `scripts/mediator-route.ts`.

```ts
createAgent({ app, publicUrl, db, walletKey, label, contexts }): Promise<KitAgent>      // mounts /didcomm and /.well-known/did.json
agent.offerCredential({ credential, onState }): Promise<{ id, invitationUrl }>          // onState: connected | offered | issued | declined | failed
agent.requestPresentation({ query, domain, onResult }): Promise<{ id, invitationUrl }>  // onResult: { id, presentation, challenge, domain, connectionId } | { id, declined: true }
agent.requestPresentation({ …, connectionId })                                          // on an open connection: no invitation
agent.offerCredential({ …, connectionId, holder })                                      // refuses any other wallet
agent.forget(id), agent.forgetOlderThan(date)                                           // delete all that is kept for an exchange
createStatusList({ db, issuer, url, sign }): { allocate(), revoke(index), credential() }
```

`onState` and `onResult` are registered at startup by exchange kind, and exchanges are in the database, so they
survive restarts. Nothing in the kit expires by itself: a service that says it keeps nothing calls `forget` when an
exchange ends and clears abandoned ones on a timer. The store and Utopia ID do. `@cognitive-proof/didcomm-test-wallet` is the headless holder, a library and a command: `accept <invitation>`, `list`,
`present <invitation> [--decline]`, through a mediator with `MEDIATOR_INVITATION` or directly on localhost.

## Verifier

```
POST /verify-presentation
{ "presentation": {…}, "challenge": "…", "domain": "…", "expectedTypes": ["<type id>"] }
→ 200 { "verified": bool, "holder": "did:key:…",
        "presentation": { "status": "pass|fail|…", "code"?, "message"? },
        "credentials": [ { …the /verify report…, "disclosed": { …credentialSubject… } } ],
        "errors": [] }
```

`verified` needs the holder's proof, challenge and domain to match, every credential to verify, every
`credentialSubject.id` to equal `holder`, and every expected type to be present. `disclosed` is `null` when that credential's own proof fails. With no credentials
and no expected types, it proves only control of the holder's DID. `/verify` gains a `status` stage:
revoked is `fail` (`CREDENTIAL_REVOKED`); an unreachable list is `indeterminate`. **Callers treat anything but
`verified: true` as a refusal**, and check the challenge is one they issued and hasn't been used.

## Utopia ID

OpenID Connect at issuer `https://id.utopia-world.dev`: authorization code with PKCE (S256), exact redirect URIs,
signed ID tokens, JWKS. `sub` is pairwise: an HMAC of the citizen number and the client id under a secret key.

| Scope | Claims | Reveals |
|---|---|---|
| `openid` | `sub` | `citizen_number` (to Utopia ID only) |
| `profile` | `given_name`, `family_name` | those fields |
| `birthdate` | `birthdate` | `birth_date` |
| `citizen_number` | `citizen_number` | (already revealed) |

`picture` isn't offered: it would mean storing portraits. There is no email in the Citizen Card. Better Auth requires one, so each app maps `<sub>@id.utopia-world.dev`, marked
unverified, and never sends to it. The hospital asks for `openid profile citizen_number`.

## Hospital and store

- Before issuing, the hospital requests a Citizen Card presentation on the wallet's connection, checks its
  `citizen_number` is the logged-in patient's, and binds the result to that presentation's `holder`.
- One credential per test. Ranges are documented survivable extremes with a source; no source, no test.
- The store asks for one lab result (`test_name`, `low`, `high`, `unit`, `finding`), says why, and stores nothing.

## Every service

The kit is a private package: `npm install` and image builds need `NODE_AUTH_TOKEN`, a GitHub token with `read:packages`
(`docker build --secret id=NODE_AUTH_TOKEN,env=NODE_AUTH_TOKEN`; in Cloud Build, the secret `github-packages-token`).
All of them together are tested by [e2e](../e2e/README.md).

The rules in PLAN.md ("What every service repo must provide"). State in MongoDB, able to run on Firestore's MongoDB
compatibility (no transactions, change streams or `$lookup`). Scales to zero: no in-memory pending state.
