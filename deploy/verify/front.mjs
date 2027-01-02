// verify.utopia-world.dev: the Utopia Verifier's page, in front of the credential checks that Utopia ID, the hospital, the
// store and the delegation service call. Anything that isn't the page or one of its forwards goes to
// credential-verifying-service as it is, so its paths (/verify, /verify-presentation, /credential-types, /health) answer as
// they do without the page.
import { readdirSync, readFileSync } from 'node:fs'
import http from 'node:http'
import { createRequire } from 'node:module'
import path from 'node:path'
import { pathToFileURL } from 'node:url'
import { gzipSync } from 'node:zlib'

const CHECKS = process.env.CHECKS_DIR ?? '/app'
const PAGE = process.env.PAGE_DIR ?? '/app/page'
const load = (file) => import(pathToFileURL(path.join(CHECKS, 'dist', file)))
const [{ createApp }, { loadConfig }, { CredentialVerifier }] = [await load('http.js'), await load('config.js'), await load('pipeline.js')]
const express = createRequire(path.join(CHECKS, 'package.json'))('express')

// ---- The page: a few files, kept in memory

const TYPES = { '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.css': 'text/css; charset=utf-8', '.wasm': 'application/wasm', '.pem': 'text/plain; charset=utf-8', '.jsonld': 'application/ld+json' }
const files = new Map(
  readdirSync(PAGE, { recursive: true, withFileTypes: true })
    .filter((entry) => entry.isFile())
    .map((entry) => {
      const file = path.join(entry.parentPath, entry.name)
      const type = TYPES[path.extname(file)]
      if (!type) throw new Error(`no type for ${file}`)
      const body = readFileSync(file)
      return [`/${path.relative(PAGE, file)}`, { type, body, gzip: gzipSync(body) }]
    }),
)
if (!files.has('/index.html')) throw new Error(`no page in ${PAGE}`)
files.set('/', files.get('/index.html'))

const PAGE_HEADERS = {
  // c2pa-rs is WebAssembly in a worker. It reads the DID documents of whoever signed a file, so any https host may be asked
  'Content-Security-Policy':
    "default-src 'none'; script-src 'self' 'wasm-unsafe-eval'; worker-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; media-src 'self' data: blob:; font-src 'self' data:; connect-src 'self' https: data: blob:; form-action 'none'; frame-ancestors 'none'; base-uri 'none'",
  'X-Content-Type-Options': 'nosniff',
  'X-Frame-Options': 'DENY',
  'Referrer-Policy': 'no-referrer',
  'Strict-Transport-Security': 'max-age=31536000',
}

// ---- What the page asks of services that don't allow browsers' requests: only these hosts

const FORWARDS = {
  '/trust-registry/performers/': 'https://performers-registry.utopia-world.dev/',
  '/trust-registry/guild/': 'https://registry.cognitive-proof.com/',
  '/status-lists/guild/': 'https://consent.cognitive-proof.com/',
  '/crls/utopia/': 'https://ca.utopia-world.dev/',
}
const MAX_ASKED = 2 * 1024 * 1024
const MAX_ANSWERED = 30 * 1024 * 1024 // Cloud Run answers with 32 MB at most

async function forward(req, res, base, rest) {
  const refuse = (status, error) => res.status(status).json({ error })
  if (!['GET', 'HEAD', 'POST'].includes(req.method)) return refuse(405, 'method not allowed')
  // Resolved against the host, a path can't lead to another one
  const url = new URL(base)
  const at = rest.indexOf('?')
  url.pathname = `/${at < 0 ? rest : rest.slice(0, at)}`
  url.search = at < 0 ? '' : rest.slice(at)
  const parts = []
  let size = 0
  for await (const part of req) {
    if ((size += part.length) > MAX_ASKED) return refuse(413, 'too large')
    parts.push(part)
  }
  try {
    const answer = await fetch(url, {
      method: req.method,
      headers: { accept: req.get('accept') ?? '*/*', ...(req.get('content-type') ? { 'content-type': req.get('content-type') } : {}) },
      body: req.method === 'POST' ? Buffer.concat(parts) : undefined,
      redirect: 'error',
      signal: AbortSignal.timeout(30_000),
    })
    if (Number(answer.headers.get('content-length') ?? 0) > MAX_ANSWERED) return refuse(502, 'the answer is too large')
    const body = Buffer.from(await answer.arrayBuffer())
    if (body.length > MAX_ANSWERED) return refuse(502, 'the answer is too large')
    // For the page's own code to read, never to show: these come from other hosts
    res.status(answer.status).set({ 'Content-Type': answer.headers.get('content-type') ?? 'application/octet-stream', 'X-Content-Type-Options': 'nosniff', 'Content-Security-Policy': "default-src 'none'; sandbox", 'Cache-Control': 'no-store' }).end(body)
  } catch (error) {
    console.error(`${url.host}:`, error.cause?.code ?? error.message)
    if (!res.headersSent) refuse(502, `${url.host} didn't answer`)
  }
}

// ---- Together

const verifier = new CredentialVerifier(loadConfig(process.env.VERIFIER_CONFIG))
const app = express()
app.disable('x-powered-by')
app.use((req, res, next) => {
  const file = files.get(req.path)
  if (file && ['GET', 'HEAD'].includes(req.method)) {
    const zipped = /\bgzip\b/.test(req.get('accept-encoding') ?? '')
    // The build names what is in /assets by its content
    res.set({ ...PAGE_HEADERS, 'Content-Type': file.type, 'Cache-Control': req.path.startsWith('/assets/') ? 'public, max-age=31536000, immutable' : 'no-cache', Vary: 'Accept-Encoding', ...(zipped ? { 'Content-Encoding': 'gzip' } : {}) })
    return void res.end(zipped ? file.gzip : file.body)
  }
  const prefix = Object.keys(FORWARDS).find((prefix) => req.path.startsWith(prefix))
  if (prefix) return void forward(req, res, FORWARDS[prefix], req.originalUrl.slice(prefix.length)).catch(next)
  next()
})
app.use(createApp(verifier))
const port = Number(process.env.PORT ?? 8080)
http.createServer(app).listen(port, () => console.log(`verify on :${port}: the page (${files.size - 1} files), and checks of ${verifier.config.credentialTypes.length} credential types`))
