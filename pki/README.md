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
