# Deploying the CA over live data

[`deploy.sh`](deploy.sh) deploys a clean `ca-example-cawg` checkout. Deploy PixelPusher, the Newspaper and Type-O first: they have to read `/crl` and
`/root.crl` before the CA issues from an intermediate.

## What the first start changes

The CA keeps its data in the bucket `utopia-world-identity-ca-data`. The root key and certificate stay in Secret Manager, and don't change.

| In the bucket | At the first start of the version with an intermediate |
|---|---|
| `state.json` | Read as it is and saved again. Every certificate, serial number and revocation stays |
| `service-keys.json` | Unchanged, so the CA keeps its DID and keys |
| `invitations/` | Open invitations are taken up again. Expired ones are deleted |
| `pki/intermediate.pem`, `pki/intermediate.key` | New. The root signs the intermediate, which issues every certificate from then on |

- `/crl` is signed by the intermediate instead of the root, and still lists every revoked certificate. `/root.crl` is new, signed by the root and always empty.
- **Certificates from before can't be fully revoked.** The root issued them, but their revocation is listed only in the intermediate's `/crl`. A verifier that
  wants the list signed by the certificate's own issuer won't count it. Replace such a certificate by enrolling or renewing.
- `/api/certificates` stops showing identifiers, keys and certificates, also for the old ones.

This was tried on a local copy: data written by the version live until then (`ca-example-cawg` at `5cf9cba`), with made-up names and a root made with `pki/root-g1.cnf`.

## When idle

The CA shuts down when nobody uses it, and the next request starts it. There is at most one instance, since the state is one file.

## Back up

Right before a deploy. The copy holds private keys and email addresses, so it goes in a private bucket of its own, never on a public one or in git.

```bash
gcloud --project utopia-world-identity storage buckets create gs://utopia-world-identity-ca-backup --location us-central1 --uniform-bucket-level-access --public-access-prevention
```

```bash
gcloud --project utopia-world-identity storage cp --recursive "gs://utopia-world-identity-ca-data/*" "gs://utopia-world-identity-ca-backup/$(date -u +%Y%m%dT%H%M%SZ)/"
```

Note the revision that is serving, to roll back to:

```bash
gcloud --project utopia-world-identity run services describe utopia-ca --region us-central1 --format 'value(status.latestReadyRevisionName)'
```

Delete the backup once the new version is known to work. Google also keeps anything deleted or overwritten in a bucket for 7 days (soft delete).

## Roll back

Prefer a fix and a new deploy. **The version before the intermediate publishes identifiers and whole certificates at `/api/certificates`**, including the names
in certificates issued since. It also can't start once a certificate for a person's DID was issued (`unknown variant did`).

1. Copy the current data to the backup bucket too, under another name.
2. Put the old `state.json` back. The CA forgets what it issued or revoked since the backup, and those certificates can't be revoked any more.

   ```bash
   gcloud --project utopia-world-identity storage cp gs://utopia-world-identity-ca-backup/<time>/state.json gs://utopia-world-identity-ca-data/state.json
   ```

3. Send the traffic to the old revision. It reads the state when it starts.

   ```bash
   gcloud --project utopia-world-identity run services update-traffic utopia-ca --region us-central1 --to-revisions <revision>=100
   ```

   If the old revision was still running, it has the state in memory from before: that is the same state, unless it is older than the backup.
4. Check `/health`, `/crl` and `/api/certificates`. The old version ignores `pki/`. Leave it, so that the next deploy uses the same intermediate.
5. The next `deploy.sh` sends no traffic to its new revision until you run `update-traffic utopia-ca --to-latest`.
