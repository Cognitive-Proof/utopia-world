# Utopia public keys and certificates

Everything here is public. Private keys never go in this repo: `pki/private/` is ignored by git, and the
deployed keys live in Secret Manager in `utopia-world-identity`. The trust list signer's key and the C2PA root's are only on
the computer that made them, and need a backup.

## Utopia CAWG Identity Root CA G1

The root that `ca.utopia-world.dev` (ca-example-cawg) issues CAWG identity certificates under. Validators trust it
through Utopia's CAWG identity trust list, not by its name.

| | |
|---|---|
| File | [`utopia-cawg-identity-root-g1.pem`](utopia-cawg-identity-root-g1.pem) |
| Subject | `C=XX, O=Utopia World, OU=Test: not for production trust, CN=Utopia CAWG Identity Root CA G1` |
| Key | ECDSA P-256, signed with SHA-256 |
| Serial | `4AC9CC9620A8C1380C143FDB54EFB133` |
| Valid | 2026-12-19 to 2036-12-18 |
| Extensions | Basic Constraints `CA:TRUE` (critical); Key Usage `keyCertSign`, `cRLSign` (critical); Subject Key Identifier. No EKU, no policies. |
| SHA-256 (hex) | `AA:93:E5:FF:CC:1A:D0:4C:13:70:47:1D:E9:D8:90:B4:9E:F9:14:8D:42:1A:7E:EA:AB:3B:3C:46:7F:04:12:99` |
| SHA-256 (base64url, as ca-example-cawg and `enroll-wallet --root` show it) | `qpPl_8wa0EwTcEcd6diQtJ75FI1CGn7qqzs8Rn8EEpk` |

Made with [`root-g1.cnf`](root-g1.cnf) and OpenSSL 4.1. To make a new generation (G2), copy the config, change the CN,
and add the new root to the trust list next to G1 before moving the CA over.

## Utopia C2PA Root CA G1

The root of the certificates Utopia's own services sign C2PA claims with. Validators trust it through Utopia's C2PA trust
list. Separate from the CAWG identity root, which certifies anyone with an email address.

| | |
|---|---|
| File | [`utopia-c2pa-root-g1.pem`](utopia-c2pa-root-g1.pem) |
| Subject | `C=XX, O=Utopia World, OU=Test: not for production trust, CN=Utopia C2PA Root CA G1` |
| Key | ECDSA P-256, signed with SHA-256. Only in `pki/private/utopia-c2pa-root-g1.key`, not in Secret Manager |
| Serial | `791930E8F83D137ADFD61BFCC1EB8596829310D2` |
| Valid | 2026-12-24 to 2036-12-23 |
| Extensions | Basic Constraints `CA:TRUE` (critical); Key Usage `keyCertSign`, `cRLSign` (critical); Subject Key Identifier. No EKU, no policies. |
| SHA-256 (hex) | `8D:B5:94:05:9D:C8:FC:64:8A:3E:57:34:C3:D8:CD:61:1A:7E:F9:DB:1C:F5:70:C7:55:47:22:1B:51:FD:98:16` |

Made with `trust-list/tools/c2pa_ca.py root`, which also issues under it.

## Utopia Trust List Signer G1

Signs every Utopia trust list. Validators pin this certificate: it is where their trust in the lists starts.

| | |
|---|---|
| File | [`utopia-trust-list-signer.pem`](utopia-trust-list-signer.pem) |
| Subject | `C=XX, O=Utopia World, OU=Test: not for production trust, CN=Utopia Trust List Signer G1` |
| Key | ECDSA P-384, self-signed with SHA-384. Only in `pki/private/trust-list/signer.key`, not in Secret Manager |
| Serial | `3A227F7C8FD9E507407E1BAA5D1208EC3C2CC44F` |
| Valid | 2026-12-24 to 2029-12-23 |
| SHA-256 (hex) | `04:84:C2:8C:4C:40:E8:94:1E:DB:4C:8F:07:BD:D7:54:CF:94:21:69:CA:6C:09:7A:F7:A1:4A:F3:53:C7:A7:90` |

Made with `trust-list/tools/make_signer.py`.

## Utopia Ministry of Transportation IACA

The root of mobile driving licences (ISO/IEC 18013-5 mDL) from `dmv.utopia-world.dev` (utopia-dmv). Wallets add it
as a trusted issuer. It's separate from the CAWG identity root: one root per purpose.

| | |
|---|---|
| File | [`utopia-dmv-iaca.pem`](utopia-dmv-iaca.pem) |
| Subject | `CN=Utopia Ministry of Transportation IACA, C=UT, O=Utopia Ministry of Transportation` |
| Key | ECDSA P-256 |
| Serial | `90B69DB69D870FD8A1930BB36206D2EA` |
| Valid | 2026-12-19 to 2036-12-18 |
| Extensions | Basic Constraints `CA:TRUE, pathlen:0` (critical); Key Usage `keyCertSign`, `cRLSign` (critical); Subject Key Identifier; Issuer Alternative Name `https://dmv.utopia-world.dev` |
| SHA-256 (hex) | `77:CB:DA:32:11:0E:A7:32:DE:9E:2A:7B:88:44:5B:3A:3C:33:D4:4A:AC:6E:27:E8:DE:C6:7E:62:61:B2:35:82` |
| SHA-256 (base64url) | `d8vaMhEOpzLenip7iERbOjwz1Eqsbifo3sZ-YmGyNYI` |

Made with `scripts/make-pki.ts` in utopia-dmv, with a 1-year document signer under it. In Secret Manager:
`utopia-dmv-iaca-cert`, `utopia-dmv-ds-cert`, `utopia-dmv-ds-key` (mounted into the service) and `utopia-dmv-iaca-key`
(not mounted: only for making the next document signer, before 2027-12-19).

## Issued: AUTRA's document-signing certificate

AUTRA's Ed25519 issuer key (`pki/private/autra/issuer.key`, not in git), certified by the Utopia CA at
`ca.utopia-world.dev` after did-web proofing (the key is an assertion method of `did:web:autra.utopia-world.dev`).
AUTRA serves the chain as `x5c` on `#key-1-x509` in its DID document; the deploy reads it from the
`autra-issuer-certs` secret.

| | |
|---|---|
| File | [`autra/6d8490c1b5715e9ca30a58a32059f688.chain.pem`](autra/6d8490c1b5715e9ca30a58a32059f688.chain.pem) (leaf, then the root) |
| Serial | `6d8490c1b5715e9ca30a58a32059f688` |
| Subject | `CN=autra.utopia-world.dev, O=NotSSL Example, C=US` |
| SAN | URI `https://autra.utopia-world.dev/` |
| Key usage | `digitalSignature` (critical); EKU `documentSigning` (1.3.6.1.5.5.7.3.36) |
| Valid | 2026-12-19 to 2027-12-19 |

Renew before it expires with `enroll-wallet renew` (ca-example-cawg), then update the secret and redeploy AUTRA.

## Issued: the Film Registry's document-signing certificate

The Film Registry's Ed25519 record-signing key (`pki/private/film-registry/issuer.key`, not in git), certified by the
Utopia CA after did-web proofing with `deploy/certify.sh film-registry`. The registry serves the chain as `x5c` in its
DID document and in each record; it is in the secret `film-registry-issuer-certs`.

| | |
|---|---|
| Serial | `37b87fe2f931a0530a8c998db7737085` |
| SAN | URI `https://film-registry.utopia-world.dev/` |
| Key usage | `digitalSignature` (critical); EKU `documentSigning` (1.3.6.1.5.5.7.3.36) |
| Valid | 2026-12-25 to 2027-12-25 |

To replace it before it expires, run `deploy/certify.sh film-registry` again, then redeploy the registry.
The CA certifies a key once, so from the certificate after that, each needs a new key: see the top of that script.

## Issued: the Utopia Newspaper's publisher certificate

The key that signs the Newspaper's `cawg.publisher` identity and its consent credentials (`newspaper-agent-key` in Secret
Manager), certified by the Utopia CA after did-web proofing with `deploy/certify.sh newspaper`. The key is `#publisher` in
the Newspaper's DID document; the chain is in the secret `newspaper-publisher-certs`.

| | |
|---|---|
| Serial | `51d6d8d7548ca23f322c5ada84acca0e` |
| SAN | URI `https://newspaper.utopia-world.dev/` |
| Key usage | EKU `documentSigning` (1.3.6.1.5.5.7.3.36) |
| Valid | 2026-12-25 to 2027-12-25 |

To replace it before it expires, run `deploy/certify.sh newspaper` again, then redeploy the Newspaper.
The CA certifies a key once, so from the certificate after that, each needs a new key: see the top of that script.

## Issued: the No-AI Registry's document-signing certificate

The No-AI Registry's Ed25519 credential-signing key (`pki/private/no-ai/issuer.key`, not in git), certified by the Utopia CA
after did-web proofing with `deploy/certify.sh no-ai`. The registry serves the chain as `x5c` in its DID document and in
each credential; it is in the secret `no-ai-issuer-certs`.

| | |
|---|---|
| Serial | `4fdaca9d59b56d6ebecef8113acd5cf0` |
| SAN | URI `https://no-ai.utopia-world.dev/` |
| Valid | 2026-12-26 to 2027-12-26 |

To replace it before it expires, run `deploy/certify.sh no-ai` again, then redeploy the registry.
The CA certifies a key once, so from the certificate after that, each needs a new key: see the top of that script.

## Issued: C2PA claim-signing certificates

Under the Utopia C2PA root, for Utopia's own services. Each lasts a year; `trust-list/tools/c2pa_ca.py issue` renews one
with the same key, and the service's deploy script uploads it. The keys are in `pki/private/c2pa/`.

| Service | File | Serial | Valid |
|---|---|---|---|
| Type-O | [`c2pa/type-o.chain.pem`](c2pa/type-o.chain.pem) (leaf, then the root) | `21C7C346E8228C5DDB143266E960A7AF2CDB7A96` | 2026-12-24 to 2027-12-24 |
| PixelPusher | [`c2pa/pixelpusher.chain.pem`](c2pa/pixelpusher.chain.pem) | `6BB553C14C1EFB6ACE5BBE708D8E53115C791F06` | 2026-12-24 to 2027-12-24 |
| Utopia Newspaper | [`c2pa/newspaper.chain.pem`](c2pa/newspaper.chain.pem) | `265AB8A3D1A1AAE52D89DED1BED94BDB674313D7` | 2026-12-24 to 2027-12-24 |
| Utopia Consent Registry | [`c2pa/consent.chain.pem`](c2pa/consent.chain.pem) | `186F7D21869514853828F013270716685E70E79A` | 2026-12-24 to 2027-12-24 |
| Utopia Film Registry | [`c2pa/film-registry.chain.pem`](c2pa/film-registry.chain.pem) (Ed25519) | `1A2378D3A708558E3537127132F577402F72984F` | 2026-12-24 to 2027-12-24 |
| Utopia No-AI Registry | [`c2pa/no-ai.chain.pem`](c2pa/no-ai.chain.pem) (Ed25519) | `2C93837CD936409A2084B7E437CC74117B69EC23` | 2026-12-26 to 2027-12-26 |
