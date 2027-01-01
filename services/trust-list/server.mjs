// Serves Utopia's signed trust lists at https://trust.utopia-world.dev, read-only, from a private Cloud Storage bucket.
//
// The bucket can't be public: the organization only lets its own accounts into a bucket's policy. The lists need no
// protection from this server either way: whoever uses one checks its signature against a certificate they pinned.
//
// Serves only the files the pipeline publishes: /v1/latest/<file> and /v1/seq/<N>/<file>. No dependencies.
import { createServer } from 'node:http'
import { Readable } from 'node:stream'
import { pipeline } from 'node:stream/promises'

const { BUCKET, PORT = '8080', STORAGE_URL = 'https://storage.googleapis.com' } = process.env
if (!BUCKET) throw new Error('BUCKET is required')

const FILE = /^\/(v1\/(?:latest|seq\/[1-9]\d{0,8})\/[A-Za-z0-9-]{1,80}\.(?:json|jws|pem))$/
const TOKEN_URL = 'http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default/token'
const TIMEOUT = 15_000

let token = { value: process.env.STORAGE_ACCESS_TOKEN ?? '', until: process.env.STORAGE_ACCESS_TOKEN ? Infinity : 0 }
async function accessToken() {
  if (Date.now() < token.until) return token.value
  const res = await fetch(TOKEN_URL, { headers: { 'Metadata-Flavor': 'Google' }, signal: AbortSignal.timeout(TIMEOUT) })
  if (!res.ok) throw new Error(`metadata server: HTTP ${res.status}`)
  const { access_token, expires_in } = await res.json()
  token = { value: access_token, until: Date.now() + (expires_in - 120) * 1000 }
  return token.value
}

const HOME = `Utopia's trust lists. For testing only: never trust them outside Utopia World.

/v1/latest/UTOPIA-CAWG-IDENTITY-TRUST-LIST.jws   who may certify CAWG identities
/v1/latest/UTOPIA-C2PA-TRUST-LIST.jws            who may certify C2PA claim signers
/v1/latest/UTOPIA-TRUSTED-REGISTRY-LIST.jws      which registry to ask about each credential type
/v1/seq/<N>/<file>                               every version published

The .jws is the signed list: use that one. Beside it, .json is the same list to read, and .pem, for the first
two, has the authorities it trusts now, not signed.

How to check a list: https://github.com/Cognitive-Proof/utopia-world/tree/main/trust-list#using-the-list
`

const server = createServer(async (req, res) => {
  const text = (status, body) => {
    res.writeHead(status, { 'Content-Type': 'text/plain; charset=utf-8' })
    res.end(req.method === 'HEAD' ? undefined : body)
  }
  // Any page may read the lists.
  res.setHeader('Access-Control-Allow-Origin', '*')
  res.setHeader('X-Content-Type-Options', 'nosniff')
  try {
    if (req.method !== 'GET' && req.method !== 'HEAD') {
      res.setHeader('Allow', 'GET, HEAD')
      return text(405, 'Method not allowed\n')
    }
    const path = req.url.split('?')[0]
    if (path === '/') return text(200, HOME)
    if (path === '/health') {
      res.writeHead(200, { 'Content-Type': 'application/json' })
      return res.end(req.method === 'HEAD' ? undefined : '{"status":"ok"}')
    }
    const name = FILE.exec(path)?.[1]
    if (!name) return text(404, 'Not found\n')

    const found = await fetch(`${STORAGE_URL}/${BUCKET}/${name}`, {
      method: req.method,
      headers: { Authorization: `Bearer ${await accessToken()}`, 'Accept-Encoding': 'identity' },
      signal: AbortSignal.timeout(TIMEOUT),
    })
    if (found.status === 404) {
      await found.body?.cancel()
      return text(404, 'Not found\n')
    }
    if (!found.ok) {
      await found.body?.cancel()
      throw new Error(`storage: HTTP ${found.status} for ${name}`)
    }
    for (const header of ['content-type', 'content-length', 'cache-control', 'etag', 'last-modified']) {
      const value = found.headers.get(header)
      if (value) res.setHeader(header, value)
    }
    res.writeHead(200)
    if (req.method === 'HEAD' || !found.body) return res.end()
    await pipeline(Readable.fromWeb(found.body), res)
  } catch (error) {
    console.error(error)
    // Half a file must not look like a whole one.
    if (res.headersSent) res.destroy()
    else text(502, 'The lists can’t be read just now\n')
  }
})
server.listen(Number(PORT), () => console.log(`trust lists on port ${server.address().port}`))
process.on('SIGTERM', () => server.close(() => process.exit(0)))
