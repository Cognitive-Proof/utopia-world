// Verify Utopia's published trust lists with the stock `jose` library (Node 22+).
//
//   npm install && node verify.mjs [baseUrlOrDir] [pinnedCertPath] [minSequence]
//
// Implements every check in the README's "Using the list". Trust comes from the pinned signer
// certificate, never from the x5c header. Exit status 1 if any list fails.
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { X509Certificate, createHash } from "node:crypto";
import { compactVerify, importX509 } from "jose";

const base = process.argv[2] ?? "https://trust.utopia-world.dev/v1/latest";
const pinnedPem = readFileSync(process.argv[3] ?? new URL("../../../pki/utopia-trust-list-signer.pem", import.meta.url), "utf8");
const minSequence = Number(process.argv[4] ?? 0); // persist the highest accepted value between runs

// One signer signs them all, so each file must be checked for WHICH list it holds.
const LISTS = {
  "UTOPIA-CAWG-IDENTITY-TRUST-LIST": "Utopia CAWG Identity Trust List",
  "UTOPIA-C2PA-TRUST-LIST": "Utopia C2PA Trust List",
  "UTOPIA-TRUSTED-REGISTRY-LIST": "UtopiaTrustedRegistryList", // its own format, with a type instead of a SchemeName
};

const pinned = new X509Certificate(pinnedPem);
const pinnedDer = pinned.raw;
const notBefore = new Date(pinned.validFrom);
const notAfter = new Date(pinned.validTo);
const key = await importX509(pinnedPem, "ES384");

async function get(name) {
  if (!/^https?:\/\//.test(base)) return readFileSync(join(base, name));
  const res = await fetch(`${base}/${name}`);
  if (!res.ok) throw new Error(`HTTP ${res.status} for ${name}`);
  return Buffer.from(await res.arrayBuffer());
}

// JAdES claimed signing time: integer iat (current), or legacy sigT (RFC 3339, listed in crit).
function signingTime(h) {
  if (("iat" in h) === ("sigT" in h)) throw new Error("exactly one of iat or sigT must be present");
  if ("iat" in h) {
    if (!Number.isSafeInteger(h.iat)) throw new Error(`iat must be an integer, got ${JSON.stringify(h.iat)}`);
    return new Date(h.iat * 1000);
  }
  if (!h.crit?.includes("sigT")) throw new Error("legacy sigT must be listed in crit");
  if (!/^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$/.test(h.sigT)) throw new Error(`bad sigT ${JSON.stringify(h.sigT)}`);
  return new Date(h.sigT);
}

const within = (t) => t >= notBefore && t <= notAfter;

let failed = false;
for (const [name, expected] of Object.entries(LISTS)) {
  try {
    const now = new Date();
    if (!within(now)) throw new Error(`pinned certificate is not valid now (valid ${pinned.validFrom} to ${pinned.validTo})`);

    const jws = (await get(`${name}.jws`)).toString("ascii").trim();
    const { payload, protectedHeader: h } = await compactVerify(jws, key, {
      algorithms: ["ES384"],
      crit: { sigT: true }, // only for legacy signatures; its meaning is checked in signingTime()
    });

    if (!Buffer.from(h.x5c?.[0] ?? "", "base64").equals(pinnedDer)) throw new Error("x5c is not the pinned cert");
    if (h["x5t#S256"] !== createHash("sha256").update(pinnedDer).digest("base64url")) throw new Error("x5t#S256 mismatch");

    const signed = signingTime(h);
    if (!within(signed)) throw new Error(`signing time ${signed.toISOString()} is outside the certificate validity`);

    const list = JSON.parse(new TextDecoder().decode(payload));
    const info = list.LoTE?.ListAndSchemeInformation;
    const names = info ? (info.SchemeName ?? []).filter((n) => n.lang === "en").map((n) => n.value) : [list.type];
    if (names.length !== 1 || names[0] !== expected) {
      throw new Error(`holds the wrong list: ${JSON.stringify(names)}, expected "${expected}"`);
    }
    const sequence = info ? info.LoTESequenceNumber : list.sequence;
    const nextUpdate = info ? info.NextUpdate : list.nextUpdate;
    if (!(await get(`${name}.json`)).equals(Buffer.from(payload))) throw new Error(".json differs from the signed payload");
    if (!(new Date(nextUpdate) >= now)) throw new Error(`stale: NextUpdate ${nextUpdate}`);
    if (!(sequence >= minSequence)) {
      throw new Error(`sequence ${sequence} is older than ${minSequence} (rollback?)`);
    }

    console.log(`${name}: OK (seq ${sequence}, signed ${signed.toISOString()}, next update ${nextUpdate})`);
  } catch (err) {
    console.log(`${name}: FAILED: ${err.message}`);
    failed = true;
  }
}
process.exit(failed ? 1 : 0);
