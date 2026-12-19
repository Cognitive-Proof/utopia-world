# AUTRA membership cards and the credential verifier

Dec 19, 2026 · in progress: AUTRA's side is built (branch `utopia-issuer`) and deployed

What it would take to deploy [AUTRA-guild](https://github.com/Cognitive-Proof/AUTRA-guild) at
`autra.utopia-world.dev` and have its membership credential pass
[credential-verifying-service](https://github.com/Cognitive-Proof/credential-verifying-service).

## What AUTRA issues today

- A W3C VC **1.1** JSON-LD credential, type `AUTRAMembershipCredential`.
- Signed **`Ed25519Signature2018`** (a linked-data proof) by a **`did:key`** made on first start and kept in Askar
  (SQLite in `data/`).
- Terms from an **inline `@vocab`** context (`https://autra.ut/vocab#`). No `credentialSubject.id` (bearer).
- Delivered over **DIDComm v2**, Issue Credential 2.0, JSON-LD format.
- The site: Next.js + Express, BetterAuth sign-in, **MongoDB** for users, sessions and cards.

## What the verifier needs

- A **VC-JWT** (JWS). Data Integrity / linked-data proofs are "not in this version".
- An **`x5c` certificate** in the JWS header: leaf key = signing key, SAN URI = the did:web origin, EKU
  `documentSigning`, chaining to an anchor on the trust list that was trusted at issuance time.
- **Pinned** JSON-LD contexts (never fetched; inline contexts fail) and a pinned **SHACL** shape per type.
- A **TRQP** grant: the authority's registry must say the issuer was authorized for the type at issuance time.
- `validFrom` / `validUntil` (VC 2.0 names).

| Check | AUTRA today | Result |
|---|---|---|
| Format | JSON-LD + LD proof | ✗ the verifier parses JWTs only |
| Issuer | `did:key`, new if `data/` is lost | signature would pass, but did:key has no origin for a certificate |
| Trust list | no certificate | ✗ |
| Context | inline `@vocab`, VC 1.1 context | ✗ `CONTEXT_NOT_ALLOWED` |
| SHACL | no shape | ✗ no configured type |
| TRQP | no registry, no grant | ✗ |
| Validity | `issuanceDate` / `expirationDate` | ignored (the verifier reads `validFrom` / `validUntil`) |

**The wallet sets the direction.** Open Wallet Tauri receives JSON-LD (`aries/ld-proof-vc`) and SD-JWT VC
(`dc+sd-jwt`). It doesn't take W3C VC-JWT over DIDComm or OpenID4VCI. Moving AUTRA to JWT means changing the wallet
too, so change the verifier instead.

## Recommended path: keep JSON-LD, extend the verifier

### AUTRA

**Built** on AUTRA-guild's `utopia-issuer` branch: steps 1 and 3, plus a Dockerfile and an end-to-end smoke test
(sign up → card over DIDComm v2 → proof verified against the did:web document). One change from the plan: Credo
signs `Ed25519Signature2018` only with an `Ed25519VerificationKey2018` method, which can't carry a chain, so the DID
document lists the key twice, `#key-1` (2018, named by proofs) and `#key-1-x509` (`JsonWebKey2020` with `x5c`). The
verifier takes the chain from the method whose public key matches the proof's.

1. **did:web** `did:web:autra.utopia-world.dev`, served at `/.well-known/did.json`, with the Ed25519 key loaded from
   Secret Manager (like the DMV's document signer). The issuer DID survives restarts.
2. **A certificate from the Utopia CA (done).** Serial `6d8490c1b5715e9ca30a58a32059f688`, EKU `documentSigning`, SAN
   URI `https://autra.utopia-world.dev/`, issued after did-web proofing (`enroll-wallet enroll --agent did:web:…`),
   until 2027-12-19. AUTRA's DID document serves the chain as `x5c` on `#key-1-x509` (see `pki/README.md`).
   Publish the chain as `x5c` on the key in the DID document.
3. **Published, immutable context and shape**, e.g.
   `https://autra.utopia-world.dev/contexts/AUTRAMembership/v1.jsonld` and `…/shapes/AUTRAMembership/v1.ttl`, instead
   of the inline `@vocab`. The shape pins `membership_category` values, `good_standing` as a boolean, the dates.
4. **Deploy (done):** Cloud Run over a Firestore database with MongoDB compatibility (in place of Atlas). Askar is
   gone: Credo's records and keys are in the same database, so exchanges survive restarts and the service scales to
   zero (CPU only during requests; `/didcomm` answers once the work it started is done). Secrets in Secret Manager,
   `deploy/autra/deploy.sh`. Live at `autra.utopia-world.dev`; the smoke test passes against it through the mediator.

### credential-verifying-service

1. Accept a JSON-LD credential with an embedded proof as well as a JWT; verify `Ed25519Signature2018` against the
   issuer's did:web `assertionMethod` key.
2. When there's no JWS header, take the signer certificate from `x5c` on that DID verification method. The
   trust-list checks stay the same.
3. Pin the VC 1.1 and Ed25519-2018 contexts; read `issuanceDate` / `expirationDate` for 1.1 credentials.
4. Config: an `AUTRAMembershipCredential` entry (context, shape, authority, TRQP resource), trusting the Utopia root
   (mock mode now, Utopia's signed list once it's published).
5. A Dockerfile; deploy at `verify.utopia-world.dev`.

### Governance

- **TRQP:** someone must grant AUTRA the right to issue the card. Either AUTRA governs itself, or AUTRA National is
  the authority and its branches (Arcadia, …) are the member issuers, which shows the framework better. Needs a TRQP
  registry deployed. **Done:** the Utopia Performers Registry at `https://performers-registry.utopia-world.dev`
  (authority `did:web:performers-registry.utopia-world.dev`) grants `did:web:autra.utopia-world.dev` the right to
  `issue` `https://autra.utopia-world.dev/credentials/AUTRAMembership/v1`. The verifier's config maps that authority
  to the registry's endpoint.
- **Trust list:** Utopia's signed CAWG identity list (Phase 1) isn't published yet; until then the verifier trusts the
  Utopia root directly.

### Alternative

Move AUTRA to VC-JWT: the verifier barely changes, but the wallet would need W3C VC-JWT over DIDComm.
