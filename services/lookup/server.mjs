// Utopia World's shared C2PA soft-binding repository, at https://lookup.utopia-world.dev.
//
// The published c2pa-soft-binding-server (Cognitive-Proof/c2pa-soft-binding-server), set up as Type-O's local
// repository.cjs sets it up: text watermarks (VSRMark) and excerpt fingerprints, signed originals, and manifests read
// with c2pa-rs. Signers (Type-O, the Newspaper) store manifests, bindings and originals here; anyone can look a text
// up and fetch what it finds.
//
// - Data: manifests, bindings and receipts (MongoDB plugin) and excerpt fingerprints in MONGO_DB_URI (in production
//   a Firestore database with MongoDB compatibility). Originals in a Cloud Storage bucket (DATA_BUCKET_NAME).
// - Writes: only the service accounts in SA_AUTH_ACCOUNTS (JSON: email → scopes), by Google ID token with audience
//   SA_AUTH_AUDIENCE, which is what c2pa-signing-service sends with SOFT_BINDING_AUTH=google.
// - Reads: manifests, originals and matching are open to anyone, and to pages on any site (CORS).
//
// LOOKUP_DEV=1 runs it with no auth and originals in memory, for local tests only.
import { createRequire } from 'node:module'

const require = createRequire(import.meta.url)
const express = require('express')
const dev = process.env.LOOKUP_DEV === '1'
const port = Number(process.env.PORT ?? 8080)
process.env.REPO_URI ??= `http://localhost:${port}`
if (!process.env.MONGO_DB_URI) throw new Error('MONGO_DB_URI is required')
if (!dev && !process.env.RECEIPT_SECRET) throw new Error('RECEIPT_SECRET is required')

const { createServer } = require('@cognitiveproof/softbinding-api-server')
const { createC2paManifestReader } = require('@cognitiveproof/softbinding-api-plugin-c2pa-manifest')
const { VSMARK_ALGORITHM, vsmarkExtractor } = require('@cognitiveproof/softbinding-api-plugin-vsmark')
const {
  EXCERPT_ALGORITHM,
  excerptMatcher,
  excerptExtractor,
  createMongoFingerprintStore,
} = require('@cognitiveproof/softbinding-api-plugin-excerpt')
const dataStore = require('@cognitiveproof/softbinding-api-plugin-mongodb').default
const { getMongoClient } = require('@cognitiveproof/softbinding-api-plugin-mongodb/dist/client')

/** Originals in memory (LOOKUP_DEV only): lost on restart. */
function memoryObjectStore() {
  const objects = new Map()
  const save = async (key, data, contentType) => (objects.set(key, { buffer: Buffer.from(data), contentType }), true)
  const load = async (key) => objects.get(key) ?? null
  const del = async (key) => objects.delete(key)
  return {
    saveData: save,
    loadData: load,
    deleteData: del,
    savePublicData: save,
    loadPublicData: load,
    deletePublicData: del,
    createDataLink: async () => null,
    getPublicUrl: async () => null,
    deleteDataOlderThan: async () => ({ deletedCount: 0, deletedKeys: [] }),
  }
}

function auth() {
  if (dev) return undefined
  const { serviceAccountAuthOptionsFromEnv, default: serviceAccountAuth } = require(
    '@cognitiveproof/softbinding-api-plugin-google-service-account-auth',
  )
  const options = serviceAccountAuthOptionsFromEnv()
  if (!options) throw new Error('SA_AUTH_ACCOUNTS and SA_AUTH_AUDIENCE are required (or LOOKUP_DEV=1)')
  return serviceAccountAuth(options)
}

const objectStore = dev ? memoryObjectStore() : require('@cognitiveproof/softbinding-api-plugin-gcp-bucket').default
const fingerprints = (await getMongoClient()).db().collection('excerptFingerprints')

const app = createServer({
  docs: true,
  dataStore,
  objectStore,
  auth: auth(),
  isAuthRequired: {
    manifests: () => false,
    originals: () => false,
    matches: () => false,
  },
  readManifest: createC2paManifestReader(),
  matchers: { [EXCERPT_ALGORITHM]: excerptMatcher({ originals: objectStore, store: createMongoFingerprintStore(fingerprints) }) },
  extractors: {
    [VSMARK_ALGORITHM]: vsmarkExtractor,
    [EXCERPT_ALGORITHM]: excerptExtractor,
  },
})
// Behind Cloud Run's front end: the client is the first X-Forwarded-For hop (rate limits are per client)
app.set('trust proxy', 1)
// The repository answers anything it doesn't know with 404, so /health goes in front of it
const outer = express()
outer.disable('x-powered-by')
outer.get('/health', (_req, res) => res.type('text/plain').send('ok'))
// Browsers may read the answers on any site (the Utopia Verifier's page asks from its own), so that each visitor is a client
// of their own to the rate limits. Set here, so that refusals have it too. It lets no page write: that takes an ID token, and
// a browser asks before it sends one, which isn't answered.
outer.use('/v1', (_req, res, next) => {
  res.set('Access-Control-Allow-Origin', '*')
  next()
})
outer.use(app)
outer.listen(port, () => console.log(`lookup on ${process.env.REPO_URI} (listening on :${port}${dev ? ', LOOKUP_DEV' : ''})`))
