import "./style.css";
import { anchors, phases, type Site, type Status } from "./sites";

const LABEL: Record<Status, string> = { live: "Live", building: "Building", planned: "Planned" };

const esc = (s: string) =>
  s.replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]!);

function siteCard(site: Site) {
  const link =
    site.status === "planned"
      ? `<span class="host">${esc(site.host)}</span>`
      : `<a class="host" href="https://${esc(site.host)}">${esc(site.host)}</a>`;
  const repo = site.repo
    ? `<a class="repo" href="https://github.com/${esc(site.repo)}">${esc(site.repo.split("/")[1])}</a>`
    : "";
  return `
    <article class="site ${site.status}">
      <header>
        <span class="role">${esc(site.role)}</span>
        <span class="status ${site.status}" ${site.health ? `data-health="https://${esc(site.host)}${esc(site.health)}"` : ""}>${LABEL[site.status]}</span>
      </header>
      <h3>${esc(site.name)}</h3>
      ${link}
      <p>${esc(site.description)}</p>
      ${repo ? `<footer>Source: ${repo}</footer>` : ""}
    </article>`;
}

const counts = phases.flatMap((p) => p.sites).reduce<Record<Status, number>>(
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
        <div><dt>${counts.live}</dt><dd>live</dd></div>
        <div><dt>${counts.building}</dt><dd>building</dd></div>
        <div><dt>${counts.planned}</dt><dd>planned</dd></div>
      </dl>
    </div>
  </header>

  <main class="wrap">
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

    <section class="sites">
      <h2>Sites</h2>
      ${phases
        .map(
          (p) => `
        <div class="phase">
          <div class="phase-head">
            <h3>${esc(p.title)}</h3>
            <p>${esc(p.goal)}</p>
          </div>
          <div class="grid">${p.sites.map(siteCard).join("")}</div>
        </div>`,
        )
        .join("")}
    </section>

    <section class="anchors">
      <h2>Trust anchors</h2>
      <p class="muted">Load these into a validator or wallet to trust Utopia. Each root has one purpose. Check the fingerprint before you do.</p>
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
