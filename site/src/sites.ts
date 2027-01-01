/**
 * Every site in Utopia World. Add a site here when it gets a host, and move
 * its status along as it ships. `health` is checked from the browser to show
 * whether a live site answers.
 */

export type Status = "live" | "building" | "planned";

export type Format = "mDoc" | "W3C" | "X.509";

export type Site = {
  name: string;
  /** Left out until the site has an address. */
  host?: string;
  role: string;
  description: string;
  status: Status;
  /** The repo the service comes from. */
  repo?: string;
  /** A path that answers when the site is up. */
  health?: string;
  /** The wallet credentials it issues or takes. */
  formats?: Format[];
  /** For the "Start here" sites: what you leave with, and where it works. */
  gives?: string;
  useAt?: string;
};

export type Section = {
  id: string;
  /** Its short name in the page's menu. */
  nav: string;
  title: string;
  goal: string;
  /** The order to visit the sites in, when there is one. */
  path?: { step: string; note: string }[];
  groups: { title?: string; sites: Site[] }[];
};

export const sections: Section[] = [
  {
    id: "start",
    nav: "Start here",
    title: "Then, fill your wallet",
    goal: "Everything in Utopia begins with one of these three. Get one, or all of them.",
    groups: [
      {
        sites: [
          {
            name: "Utopia Ministry of Transportation",
            host: "dmv.utopia-world.dev",
            role: "Credential issuer",
            description: "Issues ISO 18013-5 mobile driving licences over OpenID4VCI.",
            status: "live",
            repo: "Cognitive-Proof/utopia-dmv",
            health: "/health",
            formats: ["mDoc"],
            gives: "Driving licence",
            useAt: "Movie Rental, when it opens",
          },
          {
            name: "Utopia Citizenship Office",
            host: "citizens.utopia-world.dev",
            role: "Credential issuer",
            description:
              "Issues the Citizen Card, which the hospital checks before it hands over a result. Holders choose which fields to show. Citizenship is self-declared, and the card says so.",
            status: "live",
            repo: "Cognitive-Proof/utopia-citizenship",
            health: "/health",
            formats: ["W3C"],
            gives: "Citizen Card",
            useAt: "Utopia ID, the hospital, the Film and No-AI registries",
          },
          {
            name: "Utopia Certificate Authority",
            host: "ca.utopia-world.dev",
            role: "Certificate authority",
            description:
              "Issues X.509 certificates for CAWG identity assertions to wallets over DIDComm v2: web enrollment, email codes and did:web agents. Publishes its CRL and every certificate it issues.",
            status: "live",
            repo: "Cognitive-Proof/ca-example-cawg",
            health: "/health",
            formats: ["X.509"],
            gives: "Signing certificate",
            useAt: "Type-O, PixelPusher, the Newspaper, Utopia Consent",
          },
        ],
      },
    ],
  },
  {
    id: "mdoc",
    nav: "mDoc",
    title: "mDoc: use your driving licence",
    goal: "For the mobile driving licence (mDoc, ISO 18013-5) from the Ministry of Transportation.",
    groups: [
      {
        sites: [
          {
            name: "Utopia Movie Rental",
            role: "Age check",
            description:
              "Rent a film with an age limit by showing your driving licence. The shop will ask only whether you're old enough, not for your name, address or date of birth.",
            status: "planned",
            formats: ["mDoc"],
          },
        ],
      },
    ],
  },
  {
    id: "w3c",
    nav: "W3C",
    title: "W3C: use verifiable credentials",
    goal: "These sites work only with W3C verifiable credentials, exchanged with your wallet over DIDComm v2. Test data only, not medical advice.",
    path: [
      { step: "Citizen Card", note: "from the Citizenship Office" },
      { step: "Utopia ID", note: "sign in with the card" },
      { step: "Hospital", note: "collect a lab result" },
      { step: "Health Food Store", note: "show the result" },
    ],
    groups: [
      {
        sites: [
          {
            name: "Utopia Hospital",
            host: "hospital.utopia-world.dev",
            role: "Credential issuer",
            description:
              "Sign in with Utopia ID, order a lab test and get the result in your wallet as a revocable credential, valid for 90 days. Every range is the documented extreme a human has survived: accurate, and no use at all.",
            status: "live",
            repo: "Cognitive-Proof/utopia-hospital",
            health: "/health",
            formats: ["W3C"],
          },
          {
            name: "Utopia Health Food Store",
            host: "store.utopia-world.dev",
            role: "Credential verifier",
            description:
              "Show it one lab result from the hospital. It checks that the result is genuine, authorized and not revoked, then recommends what everybody needs: food and water. No account, and nothing for sale.",
            status: "live",
            repo: "Cognitive-Proof/utopia-health-store",
            health: "/health",
            formats: ["W3C"],
          },
          {
            name: "AUTRA",
            host: "autra.utopia-world.dev",
            role: "Credential issuer",
            description:
              "The performers' guild. Members sign up and get a W3C membership card over DIDComm v2, signed by AUTRA's did:web, with a published context and SHACL shape. Its signing key also holds a Utopia CA certificate, and the Performers Registry authorizes it.",
            status: "live",
            repo: "Cognitive-Proof/AUTRA-guild",
            health: "/health",
            formats: ["W3C"],
          },
        ],
      },
    ],
  },
  {
    id: "create",
    nav: "Create",
    title: "Create and publish",
    goal: "Make something, sign it with your certificate, and publish it with its Content Credentials.",
    groups: [
      {
        sites: [
          {
            name: "Type-O",
            host: "type-o.utopia-world.dev",
            role: "Text editor",
            description:
              "A plain-text editor that signs what you write with a C2PA manifest and an invisible watermark, and stores it in Utopia Lookup. A wallet with a Utopia certificate can sign as the text's creator. Paste any text to find where it came from.",
            status: "live",
            repo: "Cognitive-Proof/utopia-type-o",
            health: "/health",
            formats: ["X.509"],
          },
          {
            name: "PixelPusher",
            host: "pixelpusher.utopia-world.dev",
            role: "Image editor",
            description:
              "A pixel-art editor that exports images with an embedded C2PA manifest. A wallet with a Utopia certificate can add its CAWG identity over DIDComm.",
            status: "live",
            repo: "Cognitive-Proof/utopia-pixelpusher",
            health: "/api/health",
            formats: ["X.509"],
          },
          {
            name: "Utopia Newspaper",
            host: "newspaper.utopia-world.dev",
            role: "Publisher",
            description:
              "Contributors submit signed text and photos; their wallet consents to publication with a CAWG consent credential; the paper publishes it under its own C2PA manifest, linked to the contributor's, and stores it in Utopia Lookup.",
            status: "live",
            repo: "Cognitive-Proof/utopia-newspaper",
            health: "/api/posts",
            formats: ["X.509"],
          },
          {
            name: "Utopia Consent",
            host: "consent.utopia-world.dev",
            role: "Consent registry",
            description:
              "Shows the more complicated consent relationships behind one photo: several people, rights holders, and a contract for each purpose. Each person signs, declines or withdraws with their own wallet, and the finished photo carries every consent.",
            status: "live",
            repo: "Cognitive-Proof/utopia-consent",
            formats: ["X.509", "W3C"],
          },
        ],
      },
    ],
  },
  {
    id: "registries",
    nav: "Registries",
    title: "Registries",
    goal: "Public records that anyone can check.",
    groups: [
      {
        title: "Who may issue a credential",
        sites: [
          {
            name: "Utopia Citizenship Registry",
            host: "citizenship-registry.utopia-world.dev",
            role: "TRQP registry",
            description:
              "Governs who may issue the Citizen Card, and authorizes the Citizenship Office to do it.",
            status: "live",
            repo: "Cognitive-Proof/citizenship-registry-trqp",
            health: "/health",
          },
          {
            name: "Utopia Health Registry",
            host: "health-registry.utopia-world.dev",
            role: "TRQP registry",
            description:
              "Governs who may issue health credentials, and authorizes the hospital to issue lab results. Answers TRQP authorization queries, including as of a past time.",
            status: "live",
            repo: "Cognitive-Proof/health-registry-trqp",
            health: "/health",
          },
          {
            name: "Utopia Performers Registry",
            host: "performers-registry.utopia-world.dev",
            role: "TRQP registry",
            description:
              "Governs who may issue performer credentials (AUTRA membership cards, likeness consent). Answers TRQP authorization queries, including as of a past time, and takes signed access requests.",
            status: "live",
            repo: "Cognitive-Proof/performers-registry-trqp",
            health: "/health",
          },
          {
            name: "Utopia Music Registry",
            host: "music-registry.utopia-world.dev",
            role: "TRQP registry",
            description: "Another authority, so validators handle more than one registry and scope.",
            status: "planned",
            repo: "Cognitive-Proof/cawg-trqp-verifer",
          },
        ],
      },
      {
        title: "Records about works",
        sites: [
          {
            name: "Utopia Film Registry",
            host: "film-registry.utopia-world.dev",
            role: "Film registry",
            description:
              "Filmmakers register a film with its cast and crew and get a permanent URL for the cawg.registry assertion in every encode's manifest. Each version of an entry can be downloaded as a signed VC-JWT record.",
            status: "live",
            repo: "Cognitive-Proof/utopia-film-registry",
            health: "/health",
            formats: ["W3C"],
          },
          {
            name: "Utopia No-AI Registry",
            host: "no-ai.utopia-world.dev",
            role: "Credential issuer",
            description:
              "Declare that an image was made without generative AI. The registry checks what the file says about itself, backs you with a credential inside the image, and can revoke it later.",
            status: "live",
            repo: "Cognitive-Proof/utopia-no-ai",
            health: "/health",
            formats: ["W3C", "X.509"],
          },
        ],
      },
    ],
  },
  {
    id: "utilities",
    nav: "Utilities",
    title: "Utilities",
    goal: "Shared services that the other sites, and your wallet, rely on.",
    groups: [
      {
        sites: [
          {
            name: "Utopia ID",
            host: "id.utopia-world.dev",
            role: "Login provider",
            description:
              "Sign in with your Citizen Card. An OpenID Connect provider whose only login method is presenting the card from a wallet. The hospital uses it to sign patients in.",
            status: "live",
            repo: "Cognitive-Proof/utopia-id",
            health: "/health",
            formats: ["W3C"],
          },
          {
            name: "Utopia Verifier",
            host: "verify.utopia-world.dev",
            role: "Verifier",
            description:
              "Paste a text or choose a file to see who signed it, whether it changed and whether its consents still stand. Utopia ID, the hospital and the health food store also use it to check credentials.",
            status: "live",
            repo: "Cognitive-Proof/utopia-verifier",
            health: "/health",
          },
          {
            name: "Utopia Lookup",
            host: "lookup.utopia-world.dev",
            role: "Soft-binding repository",
            description:
              "Where Utopia's apps store each manifest, its signed original and the text's watermark and excerpt fingerprints. Anyone can look up a copied text, by its invisible watermark or a dozen of its words, and fetch the manifest it came from.",
            status: "live",
            repo: "Cognitive-Proof/c2pa-soft-binding-server",
            health: "/health",
          },
          {
            name: "Utopia Delegation Service",
            host: "delegate.utopia-world.dev",
            role: "Delegated signing",
            description:
              "Let an AI agent sign files for you, in one role and for a few days. You approve it with your Citizen Card and can revoke it at any time.",
            status: "live",
            repo: "Cognitive-Proof/utopia-delegate",
            health: "/health",
            formats: ["W3C"],
          },
          {
            name: "Utopia Agent",
            host: "agent.utopia-world.dev",
            role: "AI agent",
            description:
              "Connect your wallet and ask it, in a chat, to do something on a website for you, such as reserving a film. Your wallet asks before it visits a new site, and only you can agree to terms or show a credential. It works with Open Wallet, with a mediator set up.",
            status: "live",
            repo: "Cognitive-Proof/utopia-agent",
            health: "/api/me",
          },
          {
            name: "Utopia Mediator",
            host: "mediator.utopia-world.dev",
            role: "DIDComm mediator",
            description: "Relays DIDComm messages for wallets that can't be reached directly.",
            status: "planned",
            repo: "Cognitive-Proof/didcomm-mediator",
          },
        ],
      },
    ],
  },
  {
    id: "trust",
    nav: "Trust lists",
    title: "Trust lists",
    goal: "Signed lists that tell validators what to trust in Utopia.",
    groups: [
      {
        sites: [
          {
            name: "Utopia Trust Lists",
            host: "trust.utopia-world.dev",
            role: "Trust lists",
            description:
              "Two signed lists (ETSI TS 119 602, JAdES JWS) of the roots validators should trust: one for CAWG identity, one for the C2PA claims Utopia's own services sign. Utopia is the scheme operator.",
            status: "live",
            repo: "Cognitive-Proof/utopia-world",
            health: "/health",
          },
          {
            name: "Trusted Registry List",
            host: "trust.utopia-world.dev",
            role: "Trust list",
            description:
              "A third list by the same signer: which registry answers for each credential type, and its TRQP endpoint.",
            status: "live",
            repo: "Cognitive-Proof/utopia-world",
            health: "/health",
          },
        ],
      },
    ],
  },
];

/** Utopia's root, as published in pki/. */
export const anchors = [
  {
    name: "Utopia Trust List Signer G1",
    file: "/pki/utopia-trust-list-signer.pem",
    purpose: "Signs the lists at trust.utopia-world.dev. Pin this one, and the lists give you the CAWG and C2PA roots below",
    key: "ECDSA P-384 · valid 2026-12-24 to 2029-12-23",
    sha256Hex:
      "04:84:C2:8C:4C:40:E8:94:1E:DB:4C:8F:07:BD:D7:54:CF:94:21:69:CA:6C:09:7A:F7:A1:4A:F3:53:C7:A7:90",
    sha256B64url: "BITCjExA6JQe20yPB73XVM-UIWnKbAl696FK81PHp5A",
  },
  {
    name: "Utopia CAWG Identity Root CA G1",
    file: "/pki/utopia-cawg-identity-root-g1.pem",
    purpose: "Root of CAWG identity certificates from ca.utopia-world.dev",
    key: "ECDSA P-256 · valid 2026-12-19 to 2036-12-18",
    sha256Hex:
      "AA:93:E5:FF:CC:1A:D0:4C:13:70:47:1D:E9:D8:90:B4:9E:F9:14:8D:42:1A:7E:EA:AB:3B:3C:46:7F:04:12:99",
    sha256B64url: "qpPl_8wa0EwTcEcd6diQtJ75FI1CGn7qqzs8Rn8EEpk",
  },
  {
    name: "Utopia C2PA Root CA G1",
    file: "/pki/utopia-c2pa-root-g1.pem",
    purpose: "Root of the certificates Utopia's own services will sign C2PA claims with",
    key: "ECDSA P-256 · valid 2026-12-24 to 2036-12-23",
    sha256Hex:
      "8D:B5:94:05:9D:C8:FC:64:8A:3E:57:34:C3:D8:CD:61:1A:7E:F9:DB:1C:F5:70:C7:55:47:22:1B:51:FD:98:16",
    sha256B64url: "jbWUBZ3I_GSKPlc0w9jNYRp--dsc9XDHVUciG1H9mBY",
  },
  {
    name: "Utopia Ministry of Transportation IACA",
    file: "/pki/utopia-dmv-iaca.pem",
    purpose: "Root of mobile driving licences (ISO 18013-5 mDL) from dmv.utopia-world.dev",
    key: "ECDSA P-256 · valid 2026-12-19 to 2036-12-18",
    sha256Hex: "77:CB:DA:32:11:0E:A7:32:DE:9E:2A:7B:88:44:5B:3A:3C:33:D4:4A:AC:6E:27:E8:DE:C6:7E:62:61:B2:35:82",
    sha256B64url: "d8vaMhEOpzLenip7iERbOjwz1Eqsbifo3sZ-YmGyNYI",
  },
];
