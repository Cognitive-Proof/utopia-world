import { anchors } from "./sites";

/** A step: what to do, in HTML that is ours, and the commands for it. */
export type Step = { text: string; code?: string };

export type Wallet = {
  name: string;
  kind: string;
  description: string;
  runsOn: string;
  /** Where to read the source, on the branch that `steps` builds. */
  source: string;
  steps: Step[];
  note?: string;
};

const cawgRoot = anchors.find((a) => a.name === "Utopia CAWG Identity Root CA G1")!;
const CA = `<a href="https://ca.utopia-world.dev/wallet">ca.utopia-world.dev/wallet</a>`;

/** Bifold's CAWG and Utopia work isn't on its main branch yet. When it is, make this "main". */
const BIFOLD_BRANCH = "feat/cawg-cert-enroll";
const BIFOLD = `https://github.com/Cognitive-Proof/bifold-wallet`;
const bifoldPage = (path = "") => `${BIFOLD}/blob/${BIFOLD_BRANCH}/${path}`;

export const wallets: Wallet[] = [
  {
    name: "Open Wallet",
    kind: "On your computer",
    description: "A desktop wallet written in Rust, with a small app window. The quicker of the two to build.",
    runsOn: "macOS and Linux. Windows should work, but isn't tested.",
    source: "https://github.com/Cognitive-Proof/didcomm-tauri-wallet",
    steps: [
      {
        text: `Install <a href="https://rustup.rs">Rust</a> 1.89 or later, and <a href="https://tauri.app/start/prerequisites/">what Tauri needs</a> on your system.`,
      },
      {
        text: "Download it, build it and start it.",
        code: `git clone https://github.com/Cognitive-Proof/didcomm-tauri-wallet.git
cd didcomm-tauri-wallet
cargo run --locked -p owt-wallet`,
      },
      {
        text: `Trust Utopia: download the <a href="${cawgRoot.file}" download>CAWG identity root</a>. In the wallet, open Settings → Trusted certificates, choose that file, and tick “Trust it for my signing certificates (CAWG)”.`,
      },
      { text: `Get your signing certificate: copy the invitation at ${CA} into the wallet's Certificates tab.` },
    ],
  },
  {
    name: "Bifold",
    kind: "On your phone",
    description: "A mobile wallet made with React Native: a fork of the open-source Bifold, with Utopia's credentials and signing added.",
    runsOn: "Android. It has an iOS app too, but we haven't built that one with these steps.",
    source: `${BIFOLD}/tree/${BIFOLD_BRANCH}`,
    steps: [
      {
        text: `Install Node.js 22, JDK 17 and Android Studio, and connect a phone or start an emulator. Set <code>JAVA_HOME</code> to JDK 17 and <code>ANDROID_HOME</code> to the Android SDK. <a href="${bifoldPage("README.md#setup")}">Bifold's README</a> has the details.`,
      },
      {
        text: "Download it and build its packages.",
        code: `git clone -b ${BIFOLD_BRANCH} ${BIFOLD}.git
cd bifold-wallet
corepack enable
yarn install
yarn build`,
      },
      {
        text: "Trust Utopia: put the fingerprint of its CAWG identity root in the app's settings file.",
        code: `echo "CAWG_ACCEPTED_ROOTS=${cawgRoot.sha256B64url}" >> samples/app/.env`,
      },
      {
        text: "Start the packager, and leave it running.",
        code: `cd samples/app
yarn start`,
      },
      { text: "In a second terminal, in the same folder, install the app and open it.", code: "yarn android" },
      {
        text: "Open the app and choose a PIN. In its menu (Settings), tap the version number until Developer options opens. Turn on DIDComm v2 there, then close the app and open it again.",
      },
      { text: `Get your signing certificate: scan the invitation at ${CA}. On an emulator, paste its link instead: turn on “Use connection inviter capability” and “Use shareable links” in Developer options, and a link button appears at the top of the Scan screen.` },
    ],
    note: `To run it without your computer, build a standalone app in <code>samples/app/android</code>: <code>./gradlew generateCodegenArtifactsFromSchema</code>, then <code>./gradlew assembleRelease</code>.`,
  },
];
