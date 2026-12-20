# Utopia lookup

Utopia World's shared C2PA soft-binding repository, at https://lookup.utopia-world.dev. It is the published
[c2pa-soft-binding-server](https://github.com/Cognitive-Proof/c2pa-soft-binding-server) set up the way Type-O's
local `repository.cjs` sets it up: VSRMark text watermarks, excerpt fingerprints, signed originals, and manifests
read with c2pa-rs. Type-O and the Newspaper store what they sign here, and a text can be traced back to its manifest
even after it has been copied elsewhere.

| | |
|---|---|
| Look up | `POST /v1/matches/byContent?alg=com.cognitiveproof.vsmark.v1` (watermarked text) or `…excerpt.v1` (12+ words), `text/plain` body; `GET /v1/matches/byBinding` |
| Fetch | `GET /v1/manifests/{urn:c2pa:…}`, `GET /v1/originals/{urn:c2pa:…}` |
| Store | `POST /v1/manifests`, `POST /v1/bindings`, `PUT /v1/originals/{id}`: signers only |
| Other | `GET /health`, `GET /v1/services/supportedAlgorithms`, API docs at `/docs` |

A match is a pointer to a manifest, not proof of who wrote the text: check the manifest.

**Who can write.** Only the service accounts in `deploy/lookup/writers`, with a Google ID token whose audience is
`https://lookup.utopia-world.dev`: what c2pa-signing-service sends with `SOFT_BINDING_AUTH=google` and
`SOFT_BINDING_URL=https://lookup.utopia-world.dev`. Reads and matching are open.

**State.** Manifests, bindings, receipts and excerpt fingerprints in the Firestore database `lookup` (MongoDB
compatibility); originals in the private bucket `utopia-world-identity-lookup-originals`. Receipts are signed with
the `lookup-receipt-secret` secret.

## Run locally

```bash
npm ci
docker run -d --rm --name lookup-mongo -p 127.0.0.1:27031:27017 mongo:8
LOOKUP_DEV=1 PORT=3221 MONGO_DB_URI=mongodb://127.0.0.1:27031/lookup node server.mjs
```

`LOOKUP_DEV=1` turns off auth and keeps originals in memory: local tests only. On port 3221 it stands in for
Type-O's `node repository.cjs`.

Deploy with `deploy/lookup/deploy.sh`.
