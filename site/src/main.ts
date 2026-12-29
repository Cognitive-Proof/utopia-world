import "./style.css";
import { anchors, sections, type Section, type Site, type Status } from "./sites";
import { wallets, type Wallet } from "./wallets";

const LABEL: Record<Status, string> = { live: "Live", building: "Building", planned: "Coming" };

const esc = (s: string) =>
  s.replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]!);

function siteCard(site: Site) {
  const host = !site.host
    ? `<span class="host">No address yet</span>`
    : site.status === "planned"
      ? `<span class="host">${esc(site.host)}</span>`
      : `<a class="host" href="https://${esc(site.host)}">${esc(site.host)}</a>`;
  const health = site.host && site.health ? `data-health="https://${esc(site.host)}${esc(site.health)}"` : "";
  const formats = (site.formats ?? [])
    .map((f) => `<span class="format ${f.toLowerCase().replace(".", "")}">${esc(f)}</span>`)
    .join("");
  const repo = site.repo
    ? `<span>Source: <a href="https://github.com/${esc(site.repo)}">${esc(site.repo.split("/")[1])}</a></span>`
    : "";
  return `
    <article class="site ${site.status}">
      <header>
        <span class="role">${esc(site.role)}</span>
        <span class="status ${site.status}" ${health}>${LABEL[site.status]}</span>
      </header>
      ${site.gives ? `<p class="gives">${esc(site.gives)}</p>` : ""}
      <h4>${esc(site.name)}</h4>
      ${host}
      <p>${esc(site.description)}</p>
      ${site.useAt ? `<p class="use-at"><strong>Use it at</strong> ${esc(site.useAt)}</p>` : ""}
      ${formats || repo ? `<footer><span class="formats">${formats}</span>${repo}</footer>` : ""}
    </article>`;
}

function sectionBlock(s: Section) {
  const path = s.path
    ? `<ol class="path">${s.path.map((p) => `<li><strong>${esc(p.step)}</strong><span>${esc(p.note)}</span></li>`).join("")}</ol>`
    : "";
  return `
    <section class="sites" id="${esc(s.id)}">
      <h2>${esc(s.title)}</h2>
      <p class="goal">${esc(s.goal)}</p>
      ${path}
      ${s.groups
        .map(
          (g) => `
        <div class="group">
          ${g.title ? `<h3>${esc(g.title)}</h3>` : ""}
          <div class="grid">${g.sites.map(siteCard).join("")}</div>
        </div>`,
        )
        .join("")}
    </section>`;
}

function walletCard(w: Wallet) {
  const steps = w.steps
    .map((s) => `<li>${s.text}${s.code ? `<pre tabindex="0"><code>${esc(s.code)}</code></pre>` : ""}</li>`)
    .join("");
  return `
    <article class="wallet">
      <span class="role">${esc(w.kind)}</span>
      <h3>${esc(w.name)}</h3>
      <p>${esc(w.description)}</p>
      <p><strong>Runs on</strong> ${esc(w.runsOn)}</p>
      <a class="button" href="${esc(w.source)}">Source on GitHub</a>
      <h4>Build it</h4>
      <ol>${steps}</ol>
      ${w.note ? `<p class="note">${w.note}</p>` : ""}
    </article>`;
}

const counts = sections.flatMap((s) => s.groups.flatMap((g) => g.sites)).reduce<Record<Status, number>>(
  (n, s) => ((n[s.status] += 1), n),
  { live: 0, building: 0, planned: 0 },
);

document.querySelector<HTMLDivElement>("#app")!.innerHTML = `
  <div class="banner">Everything in Utopia is for testing. Never trust its roots, lists or credentials outside it.</div>

  <header class="hero">
    <div class="wrap">
      <p class="eyebrow">A fictional country for content credentials</p>
      <h1>Utopia World</h1>
      <p class="lead">
        Utopia runs a complete <abbr title="Creator Assertions Working Group">CAWG</abbr> trust ecosystem: certificate
        authorities, trust lists, TRQP registries, credential issuers, verifiers and wallets. Each service lives in its
        own repo; Utopia deploys them together under <strong>utopia-world.dev</strong> and wires up the trust between
        them, so every flow can be tried end to end.
      </p>
      <dl class="stats">
        ${(Object.keys(LABEL) as Status[])
          .filter((k) => counts[k])
          .map((k) => `<div><dt>${counts[k]}</dt><dd>${LABEL[k].toLowerCase()}</dd></div>`)
          .join("")}
      </dl>
    </div>
  </header>

  <nav class="menu" aria-label="Sections">
    <div class="wrap">
      <a href="#wallets">Get a wallet</a>
      ${sections.map((s) => `<a href="#${esc(s.id)}">${esc(s.nav)}</a>`).join("")}
      <a href="#anchors">Trust anchors</a>
    </div>
  </nav>

  <main class="wrap">
    <section class="wallets" id="wallets">
      <h2>First, get a wallet</h2>
      <p class="goal">A wallet keeps your credentials and signs for you. There are two, both open source (Apache 2.0). There's nothing to install ready-made yet, so you build one yourself. Use them only for testing.</p>
      <div class="wallet-grid">${wallets.map(walletCard).join("")}</div>
    </section>

    ${sectionBlock(sections[0])}

    <section class="how">
      <h2>How trust works in Utopia</h2>
      <ol class="flow">
        <li><strong>A root, on a list.</strong> The Utopia root CA is published on Utopia's signed CAWG identity trust list. Validators trust the list's signer, not the root's name.</li>
        <li><strong>A certificate, in a wallet.</strong> A person or service proves who they are to the Utopia CA and gets an X.509 certificate for a key that never leaves their wallet.</li>
        <li><strong>An identity, on an asset.</strong> The wallet signs a CAWG identity assertion in a C2PA manifest.</li>
        <li><strong>A lookup, for copies.</strong> Apps store each manifest in a shared lookup service with the content's watermark and fingerprints, so a copy that has lost its manifest can still be traced back to it.</li>
        <li><strong>A check, against the list.</strong> A validator follows the chain to a root on the list, checks revocation, and later asks TRQP whether a credential's issuer was authorized.</li>
      </ol>
    </section>

    ${sections.slice(1).map(sectionBlock).join("")}

    <section class="anchors" id="anchors">
      <h2>Trust anchors</h2>
      <p class="muted">Load these into a validator or wallet to trust Utopia. Each has one purpose. Check the fingerprint before you do.</p>
      ${anchors
        .map(
          (a) => `
        <div class="anchor">
          <div>
            <h3>${esc(a.name)}</h3>
            <p>${esc(a.purpose)}</p>
            <p class="muted">${esc(a.key)}</p>
          </div>
          <dl>
            <dt>SHA-256</dt><dd><code>${esc(a.sha256Hex)}</code></dd>
            <dt>base64url</dt><dd><code>${esc(a.sha256B64url)}</code></dd>
          </dl>
          <a class="button" href="${esc(a.file)}" download>Download PEM</a>
        </div>`,
        )
        .join("")}
    </section>
  </main>

  <footer class="foot">
    <div class="wrap">
      <span>Utopia World · a testbed by Cognitive Proof</span>
      <a href="https://github.com/Cognitive-Proof/utopia-world">Plan and deploy scripts</a>
    </div>
  </footer>
`;

// Live sites: show whether each one answers right now. The services don't
// send CORS headers, so an opaque response is the signal it's up.
for (const el of document.querySelectorAll<HTMLElement>("[data-health]")) {
  fetch(el.dataset.health!, { mode: "no-cors", cache: "no-store" })
    .then(() => el.classList.add("up"))
    .catch(() => {
      el.classList.add("down");
      el.textContent = "Unreachable";
    });
}
