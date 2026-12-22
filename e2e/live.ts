// The way through the deployed services, once, with a made-up citizen whose card and result are revoked at the end.
//
//   MEDIATOR_INVITATION_FILE=<file> ../utopia-id/node_modules/.bin/tsx e2e/live.ts
//
// The file holds a single-use mediator invitation: the services answer the wallet there, as this machine has no public
// address. The staff tokens for the revocations are read from Secret Manager with gcloud, and are never printed.
// Leaves an account for the made-up citizen at the office and at the hospital.
import { execFileSync } from 'node:child_process'
import { randomBytes } from 'node:crypto'
import { mkdtempSync, readFileSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import path from 'node:path'

const at = (...p: string[]) => path.join(path.resolve(import.meta.dirname, '../..'), ...p)
const { createWallet } = await import(at('utopia-id/node_modules/@cognitive-proof/didcomm-test-wallet/dist/index.js'))
const { chromium } = await import(at('utopia-id/node_modules/playwright/index.mjs'))
const { OFFICE, ID, HOSPITAL, STORE } = { OFFICE: 'https://citizens.utopia-world.dev', ID: 'https://id.utopia-world.dev', HOSPITAL: 'https://hospital.utopia-world.dev', STORE: 'https://store.utopia-world.dev' }
const mediatorInvitation = readFileSync(process.env.MEDIATOR_INVITATION_FILE!, 'utf8').trim()
const staffToken = (secret: string) => execFileSync('gcloud', ['secrets', 'versions', 'access', 'latest', '--secret', secret, '--project', 'utopia-world-identity'], { encoding: 'utf8' }).trim()

const wait = (ms: number) => new Promise((r) => setTimeout(r, ms))
async function until<T>(what: string, look: () => Promise<T | undefined | false>, ms = 60_000): Promise<T> {
  for (const end = Date.now() + ms; Date.now() < end; await wait(500)) {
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

const dir = mkdtempSync(path.join(tmpdir(), 'utopia-live-'))
const shown: any[] = []
let wallet: any, chrome: any
let cardId: string | undefined, orderId: string | undefined
const revoke = (target: string, secret: string) =>
  fetch(target, { method: 'POST', headers: { authorization: `Bearer ${staffToken(secret)}`, 'content-type': 'application/json' }, body: '{"reason":"live test"}' })
const revokeResult = () => revoke(`${HOSPITAL}/api/admin/results/${orderId}/revoke`, 'hospital-admin-token')
const revokeCard = () => revoke(`${OFFICE}/api/office/cards/${cardId}/revoke`, 'citizens-admin-token')
try {
  // Wake them all first, so that a cold start isn't mistaken for a fault
  await Promise.all([OFFICE, ID, HOSPITAL, STORE, 'https://verify.utopia-world.dev'].map((u) => fetch(`${u}/health`)))
  wallet = await createWallet({ dir: path.join(dir, 'wallet'), mediatorInvitation, onOffer: () => true, onRequest: (r: any) => (shown.push(...r.disclosures), true) })
  chrome = await chromium.launch()
  const newPage = async () => { const p = await (await chrome.newContext()).newPage(); p.setDefaultTimeout(60_000); return p }
  const call = async (page: any, target: string, body?: object) => {
    const r = await page.request.fetch(target, { method: body ? 'POST' : 'GET', headers: { origin: new URL(target).origin, 'content-type': 'application/json' }, ...(body ? { data: JSON.stringify(body) } : {}) })
    if (!r.ok()) throw new Error(`${target}: ${r.status()} ${(await r.text()).slice(0, 300)}`)
    return r.json()
  }
  const answer = async (invitation: string) => {
    const { connectionId } = await wallet.connect(invitation)
    return { connectionId, ...(await wallet.next({ connectionId, timeoutMs: 60_000 })) }
  }
  const signIn = async () => {
    const page = await newPage()
    await page.goto(`${HOSPITAL}/sign-in`)
    await page.getByRole('button', { name: 'Sign in with Utopia ID' }).click()
    await page.locator('[data-state=waiting]').waitFor()
    return { page, presented: await answer(await page.getByRole('link', { name: 'Open in wallet' }).getAttribute('href')) }
  }
  const shop = async () => {
    const page = await newPage()
    await page.goto(`${STORE}/recommendation`)
    await page.getByRole('button', { name: 'Show the QR code' }).click()
    await answer(await page.getByRole('link', { name: 'Open in a wallet on this device' }).getAttribute('href'))
    await until('the verdict', async () => !/Scan this|Checking your/.test(await page.locator('h1').first().innerText()))
    return (await page.locator('main').innerText()) as string
  }

  const office = await newPage()
  const portrait = `data:image/jpeg;base64,${readFileSync(at('utopia-citizenship/public/portraits/female.jpg')).toString('base64')}`
  await call(office, `${OFFICE}/api/auth/sign-up/email`, { email: `live-test-${Date.now()}@example.com`, password: randomBytes(32).toString('hex'), name: 'Testa' })
  const card = await call(office, `${OFFICE}/api/cards`, { given_name: 'Testa', family_name: 'Starling', birth_date: '1990-01-31', portrait })
  cardId = card.id
  const got = await answer(card.invitationUrl)
  check('the office issues a Citizen Card into a wallet', got.type === 'received', got)

  const { page, presented } = await signIn()
  check('the wallet shows Utopia ID the name and number only', presented.type === 'presented' && Object.keys(shown.at(-1)?.reveals ?? {}).sort().join() === ['citizen_number', 'family_name', 'given_name'].map((f) => `/credentialSubject/${f}`).join(), shown.at(-1)?.reveals && Object.keys(shown.at(-1).reveals))
  await page.waitForURL((u: URL) => u.origin === HOSPITAL && !u.pathname.startsWith('/api'))
  const { user } = await call(page, `${HOSPITAL}/api/auth/get-session`)
  check('signed in at the hospital as the citizen', user.citizenNumber === card.claims.citizen_number, user)

  orderId = (await call(page, `${HOSPITAL}/api/orders`, { test: 'core-temperature' })).id
  const ready = await until('the laboratory', async () => {
    try { return await call(page, `${HOSPITAL}/api/orders/${orderId}/wallet`, {}) } catch (e) { if (/: 5|: 401/.test(String(e))) throw e; return false }
  }, 120_000)
  const collecting = await answer(ready.delivery.invitationUrl)
  const result = await until('the delivery', async () => {
    const o = await call(page, `${HOSPITAL}/api/orders/${orderId}`)
    return o.delivery && !['awaiting_card', 'checking', 'offered'].includes(o.delivery.state) && o
  })
  check('the hospital checks the card, then issues the lab result', collecting.type === 'presented' && result.delivery.state === 'issued', result.delivery)
  const received = await wallet.next({ connectionId: collecting.connectionId, timeoutMs: 60_000 })
  check("the lab result is bound to the card's holder", received.type === 'received' && received.credential.credential.credentialSubject.id === wallet.did, received.type)
  const advice = await shop()
  check('the store verifies the result and recommends food and water', /food and water/i.test(advice), advice)

  check('hospital staff revoke the result', (await revokeResult()).ok)
  const revoked = await shop()
  check('the store refuses the revoked result', /revoked/i.test(revoked) && !/recommendation is/i.test(revoked), revoked)
  check('the office revokes the card', (await revokeCard()).ok)
  const refused = await signIn()
  const text = await until('the refusal', async () => { const t = await refused.page.locator('body').innerText(); return /revoked/i.test(t) && t })
  check('Utopia ID refuses the revoked card', text && refused.page.url().startsWith(ID))
} catch (error) {
  failures++
  console.error('\nFAILED', String(error).replace(/([?&]_?oob=)[^\s"&]+/g, '$1…'))
  // Whatever was issued doesn't stay valid
  if (orderId) await revokeResult().catch(() => undefined)
  if (cardId) await revokeCard().catch(() => undefined)
} finally {
  await wallet?.shutdown().catch(() => undefined)
  await chrome?.close().catch(() => undefined)
  rmSync(dir, { recursive: true, force: true })
}
console.log(failures ? `\n${failures} failed` : '\nall passed')
process.exit(failures ? 1 : 0)
