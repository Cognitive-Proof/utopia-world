# Utopia public keys and certificates

Everything here is public. Private keys never go in this repo: `pki/private/` is ignored by git, and the
deployed keys live in Secret Manager in `utopia-world-identity`.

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
