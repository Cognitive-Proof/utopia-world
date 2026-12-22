# Phase 4, end to end

Runs every Phase 4 service from its own folder beside this repo, with no fakes: both registries, the verifier with its
published configuration, the Citizenship Office, Utopia ID, the hospital and the store. One citizen then goes through
all of them, with a real browser and the kit's headless wallet, and the refusals that need several services are tried.

```bash
docker run -d --name utopia-e2e-mongo -p 127.0.0.1:27100:27017 mongo:8
../utopia-id/node_modules/.bin/tsx e2e/run.ts        # SCREENSHOTS=<folder> keeps pictures of each step
```

Different from production: the certificates come from a throwaway root made for the run, the published hosts are mapped
to this machine, the services run in development mode over http, and wallets connect directly, not through a mediator.
Each folder must be installed, and none may be running `npm run dev` (Next.js allows one development server per folder).
