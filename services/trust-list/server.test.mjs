import assert from 'node:assert/strict'
import { spawn } from 'node:child_process'
import { once } from 'node:events'
import { createServer } from 'node:http'
import { after, before, test } from 'node:test'

const LIST = '/v1/latest/UTOPIA-CAWG-IDENTITY-TRUST-LIST.jws'
const asked = []
let storage, app, base

before(async () => {
  storage = createServer((req, res) => {
    asked.push(req.url)
    if (req.headers.authorization !== 'Bearer t') return res.writeHead(401).end()
    if (req.url === `/lists${LIST}`) return res.writeHead(200, { 'Content-Type': 'application/jose', 'Cache-Control': 'public, max-age=60', 'X-Goog-Secret': 'x' }).end('a.b.c')
    if (req.url.includes('/seq/5/')) return res.writeHead(500).end('internal detail')
    res.writeHead(404).end()
  }).listen(0)
  await once(storage, 'listening')
  app = spawn(process.execPath, [new URL('./server.mjs', import.meta.url).pathname], {
    env: { ...process.env, PORT: '0', BUCKET: 'lists', STORAGE_ACCESS_TOKEN: 't', STORAGE_URL: `http://127.0.0.1:${storage.address().port}` },
    stdio: ['ignore', 'pipe', 'ignore'],
  })
  const [line] = await once(app.stdout, 'data')
  base = `http://127.0.0.1:${/port (\d+)/.exec(line)[1]}`
})
after(() => (app.kill(), storage.close()))

test('serves a list to any page', async () => {
  const res = await fetch(base + LIST, { headers: { Origin: 'https://example.com' } })
  assert.equal(await res.text(), 'a.b.c')
  assert.equal(res.headers.get('access-control-allow-origin'), '*')
  assert.equal(res.headers.get('content-type'), 'application/jose')
  assert.equal(res.headers.get('cache-control'), 'public, max-age=60')
  assert.equal(res.headers.get('x-goog-secret'), null)
})

test('answers HEAD, the home page and the health check', async () => {
  assert.equal((await fetch(base + LIST, { method: 'HEAD' })).status, 200)
  assert.match(await (await fetch(base)).text(), /testing only/)
  assert.deepEqual(await (await fetch(base + '/health')).json(), { status: 'ok' })
})

test('a file that is not there is 404, and a storage failure is not', async () => {
  assert.equal((await fetch(base + '/v1/seq/4/list-signer.pem')).status, 404)
  const failed = await fetch(base + '/v1/seq/5/list-signer.pem')
  assert.equal(failed.status, 502)
  assert.doesNotMatch(await failed.text(), /internal detail/)
})

test('never asks storage for anything else', async () => {
  asked.length = 0
  for (const path of ['/v1/', '/v1/latest/', '/v1/seq/0/a.pem', '/v1/latest/..%2Fsecret.pem', '/v2/latest/a.pem', '/v1/latest/a.key', '/v1/latest/a.pem%0a', '//x/v1/latest/a.pem']) {
    assert.equal((await fetch(base + path)).status, 404, path)
  }
  assert.equal((await fetch(base + LIST, { method: 'PUT', body: 'x' })).status, 405)
  assert.deepEqual(asked, [])
})
