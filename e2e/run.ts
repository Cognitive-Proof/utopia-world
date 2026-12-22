// See README.md. Starts everything, walks one citizen through it, and stops what it started.
import { type ChildProcess, spawn } from 'node:child_process'
import { generateKeyPairSync, randomBytes, webcrypto } from 'node:crypto'
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { createServer } from 'node:net'
import { tmpdir } from 'node:os'
import path from 'node:path'

const ROOT = path.resolve(import.meta.dirname, '../..')
const at = (...p: string[]) => path.join(ROOT, ...p)
const VERIFIER = process.env.VERIFIER_DIR ?? at('credential-verifying-service-v2')
// WALLET=bifold: Bifold's own agent code instead of the kit's wallet (see README.md for how to start it)
const { createWallet } = await import(process.env.WALLET === 'bifold' ? at('bifold-wallet/e2e/didcomm-v2/src/support/utopia-wallet.ts') : at('utopia-id/node_modules/@cognitive-proof/didcomm-test-wallet/dist/index.js'))
const { chromium } = await import(at('utopia-id/node_modules/playwright/index.mjs'))
const { MongoClient } = await import(at('utopia-id/node_modules/mongodb/lib/index.js'))
const YAML = await import(path.join(VERIFIER, 'node_modules/yaml/dist/index.js'))
const pki = await import(path.join(VERIFIER, 'scripts/pki.ts'))
const { loadConfig } = await import(path.join(VERIFIER, 'src/config.ts'))
const { CredentialVerifier } = await import(path.join(VERIFIER, 'src/pipeline.ts'))
const { createApp } = await import(path.join(VERIFIER, 'src/http.ts'))

const MONGO = process.env.MONGODB_BASE ?? 'mongodb://127.0.0.1:27100'
const SHOTS = process.env.SCREENSHOTS
const run = `e2e-${Date.now()}`
const dir = mkdtempSync(path.join(tmpdir(), 'utopia-e2e-'))
const secret = () => randomBytes(32).toString('hex')
const officeToken = secret()
const staffToken = secret()
const wait = (ms: number) => new Promise((r) => setTimeout(r, ms))
async function until<T>(what: string, look: () => Promise<T | undefined | false>, ms = 40_000): Promise<T> {
  for (const end = Date.now() + ms; Date.now() < end; await wait(250)) {
    const found = await look()
    if (found) return found
  }
  throw new Error(`timed out: ${what}`)
}

let failures = 0
function check(what: string, ok: unknown, detail?: unknown) {
  if (!ok) failures++
  console.log(`${ok ? 'ok  ' : 'FAIL'} ${what}${ok ? '' : `: ${JSON.stringify(detail)?.slice(0, 600)}`}`)
}

const children: { name: string; child: ChildProcess; output: string }[] = []
async function service(name: string, folder: string, port: number, entry: string, env: Record<string, string>) {
  const taken = await new Promise((resolve) => {
    const probe = createServer().once('error', () => resolve(true)).listen(port, () => probe.close(() => resolve(false)))
  })
  if (taken) throw new Error(`port ${port} is in use (${name})`)
  const child = spawn(process.execPath, ['--import', 'tsx', entry], {
    cwd: at(folder),
    stdio: ['ignore', 'pipe', 'pipe'],
    env: { PATH: process.env.PATH, HOME: process.env.REAL_HOME ?? process.env.HOME, NODE_ENV: 'development', PORT: String(port), PUBLIC_URL: `http://localhost:${port}`, ...env },
  })
  const entryOf = { name, child, output: '' }
  children.push(entryOf)
  for (const s of [child.stdout!, child.stderr!]) s.on('data', (d) => (entryOf.output += d))
  await until(`${name} to start`, async () => {
    if (child.exitCode !== null) throw new Error(`${name} stopped:\n${entryOf.output.slice(-2000)}`)
    return fetch(`http://localhost:${port}/health`).then((r) => r.ok, () => false)
  }, 90_000)
}

const P = { office: 4101, id: 4102, hospital: 4103, store: 4104, verifier: 4105, citizenship: 4106, health: 4107 }
const url = (port: number) => `http://localhost:${port}`
const hosts = { 'citizens.utopia-world.dev': url(P.office), 'hospital.utopia-world.dev': url(P.hospital) }

const root = await pki.makeRoot('CN=Throwaway Utopia Root')
async function identity(name: string, host: string) {
  const keys = await webcrypto.subtle.generateKey({ name: 'ECDSA', namedCurve: 'P-256' }, true, ['sign', 'verify'])
  const leaf = await pki.makeLeaf(`CN=${name}`, root, { keys, sanUri: `https://${host}` })
  const der = Buffer.from(await webcrypto.subtle.exportKey('pkcs8', keys.privateKey)).toString('base64')
  const file = path.join(dir, host)
  writeFileSync(`${file}.pem`, `-----BEGIN PRIVATE KEY-----\n${der.match(/.{1,64}/g)!.join('\n')}\n-----END PRIVATE KEY-----\n`, { mode: 0o600 })
  writeFileSync(`${file}.chain.pem`, `${leaf.cert.toString('pem')}\n${root.cert.toString('pem')}\n`)
  return { ISSUER_KEY: `${file}.pem`, ISSUER_CERTS: `${file}.chain.pem`, ISSUER_DID: `did:web:${host}` }
}

/** The published configuration, with this run's root and the registries' local addresses, and nothing else changed. */
function verifierConfig() {
  const base = path.join(VERIFIER, 'config')
  const config = YAML.parse(readFileSync(path.join(base, 'verifier.utopia.yaml'), 'utf8'))
  mkdirSync(path.join(dir, 'entries'))
  writeFileSync(path.join(dir, 'root.pem'), root.cert.toString('pem'))
  writeFileSync(path.join(dir, 'entries/root.yaml'), JSON.stringify({ name: 'Throwaway', services: [{ cert: 'root.pem', status_history: [{ status: 'trusted', since: '2025-01-01T00:00:00Z' }] }] }))
  config.trustList.mock = { entries: path.join(dir, 'entries'), baseDir: dir }
  for (const r of config.trqp.registries) {
    if (r.authority.includes('citizenship-registry')) r.endpoint = url(P.citizenship)
    if (r.authority.includes('health-registry')) r.endpoint = url(P.health)
  }
  for (const c of config.contexts) c.file = path.join(base, c.file)
  for (const t of config.credentialTypes) {
    t.context.file = path.join(base, t.context.file)
    t.shape.file = path.join(base, t.shape.file)
  }
  writeFileSync(path.join(dir, 'verifier.yaml'), YAML.stringify(config))
  return loadConfig(path.join(dir, 'verifier.yaml'))
}

const wallets: any[] = []
const browsers: any[] = []
let verifierServer: any
let mongo: any
try {
  mongo = await new MongoClient(MONGO, { serverSelectionTimeoutMS: 5000 }).connect()
  const db = (name: string) => ({ MONGODB_URI: `${MONGO}/${run}-${name}` })
  await Promise.all([
    service('citizenship registry', 'citizenship-registry-trqp', P.citizenship, 'src/server.ts', { ADMIN_TOKEN: secret() }),
    service('health registry', 'health-registry-trqp', P.health, 'src/server.ts', { ADMIN_TOKEN: secret() }),
  ])
  await wait(1100) // a credential dated before its issuer's grant is not authorized, and dates are in whole seconds
  verifierServer = createApp(
    new CredentialVerifier(verifierConfig(), {
      fetch: (target: string, init?: RequestInit) => {
        const { host, pathname, search } = new URL(target)
        return fetch(host in hosts ? `${hosts[host as keyof typeof hosts]}${pathname}${search}` : target, init)
      },
    }),
  ).listen(P.verifier)

  const jwk = generateKeyPairSync('ec', { namedCurve: 'P-256' }).privateKey.export({ format: 'jwk' })
  writeFileSync(path.join(dir, 'keys.json'), JSON.stringify({ keys: [{ ...jwk, kid: 'e2e', alg: 'ES256', use: 'sig' }] }), { mode: 0o600 })
  const clients = JSON.parse(readFileSync(at('utopia-id/config/clients.json'), 'utf8'))
  clients.clients[0].redirectUris = clients.clients[0].redirectUris.map((u: string) => u.replace('https://hospital.utopia-world.dev', url(P.hospital)))
  writeFileSync(path.join(dir, 'clients.json'), JSON.stringify(clients))
  const clientSecret = secret()
  await service('citizenship office', 'utopia-citizenship', P.office, 'server.ts', { ...db('office'), BETTER_AUTH_SECRET: secret(), WALLET_KEY: secret(), ADMIN_TOKEN: officeToken, ...(await identity('Utopia Citizenship Office', 'citizens.utopia-world.dev')) })
  await service('Utopia ID', 'utopia-id', P.id, 'server.ts', { ...db('id'), COOKIE_KEYS: secret(), SUBJECT_SECRET: secret(), WALLET_KEY: secret(), SIGNING_KEYS_FILE: path.join(dir, 'keys.json'), CLIENTS_FILE: path.join(dir, 'clients.json'), CLIENT_SECRET_UTOPIA_HOSPITAL: clientSecret, VERIFIER_URL: url(P.verifier) })
  await service('hospital', 'utopia-hospital', P.hospital, 'server.ts', { ...db('hospital'), BETTER_AUTH_SECRET: secret(), WALLET_KEY: secret(), ADMIN_TOKEN: staffToken, UTOPIA_ID_ISSUER: url(P.id), UTOPIA_ID_CLIENT_SECRET: clientSecret, VERIFIER_URL: url(P.verifier), RESULT_DELAY_SECONDS: '1', ...(await identity('Utopia Hospital', 'hospital.utopia-world.dev')) })
  await service('store', 'utopia-health-store', P.store, 'server.ts', { ...db('store'), WALLET_KEY: secret(), VERIFIER_URL: url(P.verifier) })
  console.log('everything is up\n')
  // SERVE=<file>: leave it running for a wallet app, with this run's staff tokens in the file, until interrupted
  if (process.env.SERVE) {
    writeFileSync(process.env.SERVE, JSON.stringify({ officeToken, staffToken, hosts }), { mode: 0o600 })
    await new Promise((r) => (process.once('SIGINT', r), process.once('SIGTERM', r)))
    rmSync(process.env.SERVE, { force: true })
    throw new Error('stopped')
  }

  const chrome = await chromium.launch()
  browsers.push(chrome)
  const shot = async (page: any, name: string) => { if (SHOTS) await page.screenshot({ path: path.join(SHOTS, `${name}.png`), fullPage: true }) }
  const call = async (page: any, target: string, body?: object, headers = {}) => {
    const r = await page.request.fetch(target, { method: body ? 'POST' : 'GET', headers: { origin: new URL(target).origin, 'content-type': 'application/json', ...headers }, ...(body ? { data: JSON.stringify(body) } : {}) })
    if (!r.ok()) throw new Error(`${target}: ${r.status()} ${(await r.text()).slice(0, 300)}`)
    return r.json()
  }

  /** A person: a wallet, and a Citizen Card from the office under an account of their own. */
  const portrait = `data:image/jpeg;base64,${readFileSync(at('utopia-citizenship/public/portraits/female.jpg')).toString('base64')}`
  async function citizen(given_name: string) {
    const shown: any[] = []
    const wallet = await createWallet({ dir: path.join(dir, `wallet-${given_name}`), hosts, onOffer: () => true, onRequest: (r: any) => (shown.push(...r.disclosures), true) })
    wallets.push(wallet)
    const page = await (await chrome.newContext({ baseURL: url(P.office) })).newPage()
    await call(page, `${url(P.office)}/api/auth/sign-up/email`, { email: `${given_name.toLowerCase()}@example.com`, password: secret(), name: given_name })
    const card = await call(page, `${url(P.office)}/api/cards`, { given_name, family_name: 'Starling', birth_date: '1990-01-31', portrait })
    const outcome = await answer(wallet, card.invitationUrl)
    if (outcome.type !== 'received') throw new Error(`no card: ${JSON.stringify(outcome)}`)
    await until('the office to hear', async () => (await call(page, `${url(P.office)}/api/cards/${card.id}`)).state === 'issued')
    await page.goto(`${url(P.office)}/card?id=${card.id}`)
    await page.getByRole('heading', { name: 'Your card is in your wallet' }).waitFor()
    await shot(page, `1-card-${given_name}`)
    return { wallet, shown, card, person: (await chrome.newContext()) }
  }
  async function answer(wallet: any, invitation: string) {
    const { connectionId } = await wallet.connect(invitation)
    return { connectionId, ...(await wallet.next({ connectionId, timeoutMs: 40_000 })) }
  }

  async function signIn(who: any) {
    const page = await who.person.newPage()
    page.setDefaultTimeout(60_000)
    await page.goto(`${url(P.hospital)}/sign-in`)
    await page.getByRole('button', { name: 'Sign in with Utopia ID' }).click()
    await page.locator('[data-state=waiting]').waitFor()
    await shot(page, `2-login-${who.card.claims.given_name}`)
    const presented = await answer(who.wallet, await page.getByRole('link', { name: 'Open in wallet' }).getAttribute('href'))
    return { page, presented }
  }
  async function order(page: any, test: string) {
    const made = await call(page, `${url(P.hospital)}/api/orders`, { test })
    return until('the laboratory', async () => {
      try { return await call(page, `${url(P.hospital)}/api/orders/${made.id}/wallet`, {}) } catch (e) { if (/: 5|: 401/.test(String(e))) throw e; return false }
    })
  }
  const settled = (page: any, id: string) => until('the delivery', async () => {
    const o = await call(page, `${url(P.hospital)}/api/orders/${id}`)
    return o.delivery && !['awaiting_card', 'checking', 'offered'].includes(o.delivery.state) && o
  })
  async function shop(who: any, name: string) {
    const page = await (await chrome.newContext()).newPage()
    page.setDefaultTimeout(60_000)
    await page.goto(`${url(P.store)}/recommendation`)
    await page.getByRole('button', { name: 'Show the QR code' }).click()
    const invitation = await page.getByRole('link', { name: 'Open in a wallet on this device' }).getAttribute('href')
    const presented = await answer(who.wallet, invitation!)
    await until('the verdict', async () => !/Scan this|Checking your/.test(await page.locator('h1').first().innerText()))
    await shot(page, name)
    return { presented, text: (await page.locator('main').innerText()) as string }
  }

  // ---- The way through ----
  const ada = await citizen('Ada')
  check('the office issues a Citizen Card into a wallet', true)

  const { page, presented } = await signIn(ada)
  check('the wallet shows Utopia ID the name and number only', presented.type === 'presented' && ada.shown.at(-1) && Object.keys(ada.shown.at(-1).reveals).sort().join() === ['citizen_number', 'family_name', 'given_name'].map((f) => `/credentialSubject/${f}`).join(), ada.shown.at(-1)?.reveals && Object.keys(ada.shown.at(-1).reveals))
  await page.waitForURL((u: URL) => u.origin === url(P.hospital) && !u.pathname.startsWith('/api'))
  const { user } = await call(page, `${url(P.hospital)}/api/auth/get-session`)
  check('signed in at the hospital as the citizen', user.citizenNumber === ada.card.claims.citizen_number && user.name === 'Ada Starling', user)

  const first = await order(page, 'core-temperature')
  const collecting = await answer(ada.wallet, first.delivery.invitationUrl)
  const result = await settled(page, first.id)
  check('the hospital checks the card, then issues the lab result', collecting.type === 'presented' && result.delivery.state === 'issued', result.delivery)
  const received = await ada.wallet.next({ connectionId: collecting.connectionId, timeoutMs: 20_000 })
  check('the lab result is in the wallet, bound to the card\'s holder', received.type === 'received' && received.credential.credential.credentialSubject.id === ada.wallet.did, received)
  await page.goto(`${url(P.hospital)}/results/${first.id}`)
  await wait(1500)
  await shot(page, '3-result')

  const advice = await shop(ada, '4-store')
  check('the store verifies the result and recommends food and water', /food and water/i.test(advice.text) && /11\.8/.test(advice.text), advice.text)

  // ---- What must not work ----
  const eve = await citizen('Eve')
  const second = await order(page, 'heart-rate')
  await answer(eve.wallet, second.delivery.invitationUrl)
  const stolen = await settled(page, second.id)
  check('Eve cannot collect Ada\'s result with her own card', stolen.delivery.state === 'refused', stolen.delivery)
  check('and Eve\'s wallet holds no lab result', (await eve.wallet.credentials()).length === 1)

  await fetch(`${url(P.hospital)}/api/admin/results/${first.id}/revoke`, { method: 'POST', headers: { authorization: `Bearer ${staffToken}` } }).then((r) => check('hospital staff revoke the result', r.ok, r.status))
  const revoked = await shop(ada, '5-store-revoked')
  check('the store refuses the revoked result and recommends nothing', /revoked/i.test(revoked.text) && !/recommendation is/i.test(revoked.text), revoked.text)

  await fetch(`${url(P.office)}/api/office/cards/${ada.card.id}/revoke`, { method: 'POST', headers: { authorization: `Bearer ${officeToken}`, 'content-type': 'application/json' }, body: '{"reason":"e2e"}' }).then((r) => check('the office revokes the Citizen Card', r.ok, r.status))
  ada.person = await chrome.newContext()
  const refused = await signIn(ada)
  const refusal = await until('the refusal', async () => { const t = await refused.page.locator('body').innerText(); return /revoked/i.test(t) && t })
  await shot(refused.page, '6-login-revoked')
  check('Utopia ID refuses the revoked card', refusal && refused.page.url().startsWith(url(P.id)), refused.page.url())

  if (ada.wallet.revoked) {
    const marked = await ada.wallet.revoked()
    check('Ada\'s wallet marks her card and result as revoked', marked.length === 2 && (await ada.wallet.credentials()).length === 2, marked)
    check('and Eve\'s wallet marks nothing', (await eve.wallet.revoked()).length === 0)
  }

  // ---- What is left behind ----
  const storeDb = mongo.db(`${run}-store`)
  let left = ''
  for (const { name } of await storeDb.listCollections().toArray()) left += JSON.stringify(await storeDb.collection(name).find().toArray())
  check('the store kept nothing about anybody', !left.includes(ada.wallet.did) && !/Core body temperature|LabResult.*11\.8/.test(left))
  const idDb = mongo.db(`${run}-id`)
  let atId = ''
  for (const { name } of await idDb.listCollections().toArray()) atId += JSON.stringify(await idDb.collection(name).find().toArray())
  check('Utopia ID has no portrait or birth date', !atId.includes(portrait.slice(30, 90)) && !atId.includes('1990-01-31'))
} catch (error) {
  failures++
  console.error('\nFAILED', error)
  for (const { name, output } of children) console.error(`\n--- ${name}\n${output.slice(-1500)}`)
} finally {
  for (const w of wallets) await w.shutdown().catch(() => undefined)
  for (const b of browsers) await b.close().catch(() => undefined)
  verifierServer?.closeAllConnections()
  verifierServer?.close()
  await Promise.all(children.map(({ child }) => child.exitCode !== null || new Promise((r) => (child.once('exit', r), child.kill(), setTimeout(() => child.kill('SIGKILL'), 8000).unref()))))
  if (mongo) {
    for (const name of ['office', 'id', 'hospital', 'store']) await mongo.db(`${run}-${name}`).dropDatabase().catch(() => undefined)
    await mongo.close()
  }
  rmSync(dir, { recursive: true, force: true })
}
console.log(failures ? `\n${failures} failed` : '\nall passed')
process.exit(failures ? 1 : 0)
