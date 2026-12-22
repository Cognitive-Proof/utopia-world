/**
 * Every site in Utopia World. Add a site here when it gets a host, and move
 * its status along as it ships. `health` is checked from the browser to show
 * whether a live site answers.
 */

export type Status = "live" | "building" | "planned";

export type Site = {
  name: string;
  host: string;
  role: string;
  description: string;
  status: Status;
  /** The repo the service comes from. */
  repo?: string;
  /** A path that answers when the site is up. */
  health?: string;
};

export type Phase = {
  title: string;
  goal: string;
  sites: Site[];
};

export const phases: Phase[] = [
  {
    title: "Phase 1 · Certificates",
    goal: "Anyone can get a Utopia certificate and sign CAWG identity assertions that validators trust through Utopia's list.",
    sites: [
      {
        name: "Utopia World",
        host: "utopia-world.dev",
        role: "Directory",
        description: "This page: what Utopia is, every site in it, and the trust anchors to load.",
        status: "live",
        repo: "Cognitive-Proof/utopia-world",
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
      },
      {
        name: "Utopia Trust List",
        host: "trust.utopia-world.dev",
        role: "Trust list",
        description:
          "The signed CAWG identity trust list (ETSI TS 119 602, JAdES JWS) naming the roots validators should trust for CAWG identity. Utopia is its scheme operator.",
        status: "planned",
        repo: "Cognitive-Proof/c2pa-trust-list-dev",
      },
    ],
  },
  {
    title: "Phase 2 · Governance and authorization",
    goal: "Governing organizations define credential types and authorize member issuers; validators check that authorization over TRQP.",
    sites: [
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
        name: "Utopia Film Registry",
        host: "film-registry.utopia-world.dev",
        role: "Film registry",
        description:
          "Filmmakers register a film with its cast and crew and get a permanent URL for the cawg.registry assertion in every encode's manifest. Each version of an entry can be downloaded as a signed VC-JWT record.",
        status: "building",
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
      {
        name: "Trusted Registry List",
        host: "trust.utopia-world.dev",
        role: "Trust list",
        description:
          "A second list from the same pipeline: the recognized authorities, their TRQP endpoints and the credential namespaces they answer for.",
        status: "planned",
      },
      {
        name: "Utopia Verifier",
        host: "verify.utopia-world.dev",
        role: "Verifier",
        description:
          "Checks a credential end to end: proof, CAWG binding, SHACL conformance, issuer authorization at issuance time, and status.",
        status: "planned",
        repo: "Cognitive-Proof/credential-verifying-service",
      },
    ],
  },
  {
    title: "Phase 3 · The rest of the world",
    goal: "Issuers, status lists and wallets, so every CAWG flow can run inside Utopia.",
    sites: [
      {
        name: "Utopia Ministry of Transportation",
        host: "dmv.utopia-world.dev",
        role: "Credential issuer",
        description: "Issues ISO 18013-5 mobile driving licences over OpenID4VCI.",
        status: "live",
        repo: "Cognitive-Proof/utopia-dmv",
        health: "/health",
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
      },
      {
        name: "Utopia Credential Issuer",
        host: "issuer.utopia-world.dev",
        role: "Credential issuer",
        description: "Issues W3C verifiable credentials, including identity claims aggregation credentials, with Bitstring Status List revocation.",
        status: "planned",
        repo: "Cognitive-Proof/credential-signing-service",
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
  {
    title: "Phase 4 · Provenance in use",
    goal: "Apps that sign what people make with C2PA manifests and CAWG identity, and a shared lookup that traces a copy back to its manifest.",
    sites: [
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
        name: "Type-O",
        host: "type-o.utopia-world.dev",
        role: "Text editor",
        description:
          "A plain-text editor that signs what you write with a C2PA manifest and an invisible watermark, and stores it in Utopia Lookup. A wallet with a Utopia certificate can sign as the text's creator. Paste any text to find where it came from.",
        status: "live",
        repo: "Cognitive-Proof/utopia-type-o",
        health: "/health",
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
      },
    ],
  },
];

/** Utopia's root, as published in pki/. */
export const anchors = [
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
    name: "Utopia Ministry of Transportation IACA",
    file: "/pki/utopia-dmv-iaca.pem",
    purpose: "Root of mobile driving licences (ISO 18013-5 mDL) from dmv.utopia-world.dev",
    key: "ECDSA P-256 · valid 2026-12-19 to 2036-12-18",
    sha256Hex: "77:CB:DA:32:11:0E:A7:32:DE:9E:2A:7B:88:44:5B:3A:3C:33:D4:4A:AC:6E:27:E8:DE:C6:7E:62:61:B2:35:82",
    sha256B64url: "d8vaMhEOpzLenip7iERbOjwz1Eqsbifo3sZ-YmGyNYI",
  },
];
