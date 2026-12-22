import { readFileSync } from 'node:fs'
import jsigs from 'jsonld-signatures'
import { DataIntegrityProof } from '@digitalbazaar/data-integrity'
import * as sd from '@digitalbazaar/ecdsa-sd-2023-cryptosuite'
import * as EcdsaMultikey from '@digitalbazaar/ecdsa-multikey'
const { purposes: { AssertionProofPurpose } } = jsigs
const V2 = JSON.parse(readFileSync('/Users/matthewrappard/Documents/GitHub/credential-verifying-service/config/contexts/credentials-v2.jsonld'))
const did = 'did:web:citizens.utopia-world.dev', V = 'https://citizens.utopia-world.dev/vocab/'
const CTX = 'https://citizens.utopia-world.dev/contexts/CitizenCard/v1.jsonld'
const ctx = { '@context': { '@protected': true, CitizenCardCredential: V + 'CitizenCardCredential', ...Object.fromEntries(['citizen_number','given_name','family_name','birth_date','portrait'].map(k => [k, V + k])) } }
const kp = await EcdsaMultikey.generate({ curve: 'P-256', id: did + '#key-1', controller: did })
const pub = await kp.export({ publicKey: true, includeContext: true })
const doc = { '@context': ['https://www.w3.org/ns/did/v1', 'https://w3id.org/security/multikey/v1'], id: did, verificationMethod: [pub], assertionMethod: [did + '#key-1'] }
const docs = { [V2['@id'] ?? 'https://www.w3.org/ns/credentials/v2']: V2, 'https://www.w3.org/ns/credentials/v2': V2, [CTX]: ctx, [did]: doc, [did + '#key-1']: pub }
const documentLoader = async (url) => { if (!docs[url]) throw new Error('not pinned: ' + url); return { contextUrl: null, documentUrl: url, document: docs[url] } }
const card = { '@context': ['https://www.w3.org/ns/credentials/v2', CTX], type: ['VerifiableCredential', 'CitizenCardCredential'], issuer: did, validFrom: '2026-12-22T00:00:00Z', validUntil: '2031-12-22T00:00:00Z',
  credentialStatus: { id: did.replace('did:web:','https://') + '/status/1#7', type: 'BitstringStatusListEntry', statusPurpose: 'revocation', statusListIndex: '7', statusListCredential: 'https://citizens.utopia-world.dev/status/1' },
  credentialSubject: { id: 'did:key:z6MkTest', citizen_number: 'UT-12345678', given_name: 'Ada', family_name: 'Starling', birth_date: '1990-01-01', portrait: 'data:image/jpeg;base64,' + 'A'.repeat(40000) } }
const purpose = () => new AssertionProofPurpose()
const signed = await jsigs.sign(card, { suite: new DataIntegrityProof({ signer: kp.signer(), cryptosuite: sd.createSignCryptosuite({ mandatoryPointers: ['/issuer', '/validFrom', '/validUntil', '/credentialStatus', '/credentialSubject/id'] }) }), purpose: purpose(), documentLoader })
const derived = await jsigs.derive(signed, { suite: new DataIntegrityProof({ cryptosuite: sd.createDiscloseCryptosuite({ selectivePointers: ['/credentialSubject/citizen_number'] }) }), purpose: purpose(), documentLoader })
const verify = async (c) => (await jsigs.verify(c, { suite: new DataIntegrityProof({ cryptosuite: sd.createVerifyCryptosuite() }), purpose: purpose(), documentLoader }))
const show = (l, r) => console.log(l, r.verified, r.error?.errors?.[0]?.message ?? '')
console.log('derived subject:', derived.credentialSubject, 'type', derived.type, 'status kept', !!derived.credentialStatus)
show('derived verifies:', await verify(derived))
const bad = structuredClone(derived); bad.credentialSubject.citizen_number = 'UT-00000000'; show('tampered derived:', await verify(bad))
const swap = structuredClone(derived); swap.credentialSubject.id = 'did:key:z6MkThief'; show('swapped holder:', await verify(swap))
show('undisclosed base credential presented directly:', await verify(signed))
