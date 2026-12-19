// Copies Utopia's public trust anchors from ../pki into public/ so the page
// can offer them for download. pki/ is the source of truth.
import { copyFileSync, mkdirSync, readdirSync } from "node:fs";
import { join } from "node:path";

const from = new URL("../../pki/", import.meta.url).pathname;
const to = new URL("../public/pki/", import.meta.url).pathname;
mkdirSync(to, { recursive: true });
for (const f of readdirSync(from).filter((f) => f.endsWith(".pem"))) {
  copyFileSync(join(from, f), join(to, f));
}
