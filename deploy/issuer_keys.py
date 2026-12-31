#!/usr/bin/env python3
"""The public keys of a service, for certify.sh. A key is given as its SubjectPublicKeyInfo, DER.

  issuer_keys.py listed <did.json> <key.der>          prints the fragment under which assertionMethod lists the key;
                                                      exits 1 if it doesn't
  issuer_keys.py add <jwks.json> <key.der> [<kid> <chain.pem>]
                                                      adds the key, unless it is there. Without a kid: the next key-<n>.
                                                      The chain, leaf first, becomes its x5c, there or not
"""
import base64
import json
import os
import sys

BASE58 = "123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz"
ED25519_SPKI = bytes.fromhex("302a300506032b6570032100")
P256_SPKI = bytes.fromhex("3059301306072a8648ce3d020106082a8648ce3d030107034200")


def b64(raw):
    return base64.urlsafe_b64encode(raw).rstrip(b"=").decode()


def jwk_of(der):
    if len(der) == 44 and der.startswith(ED25519_SPKI):
        return {"kty": "OKP", "crv": "Ed25519", "x": b64(der[12:])}
    if len(der) == 91 and der.startswith(P256_SPKI) and der[26] == 4:
        return {"kty": "EC", "crv": "P-256", "x": b64(der[27:59]), "y": b64(der[59:])}
    sys.exit("not an Ed25519 or P-256 key")


def multibase_of(jwk):
    raw = {k: base64.urlsafe_b64decode(jwk[k] + "=") for k in ("x", "y") if k in jwk}
    if jwk["crv"] == "Ed25519":
        data = b"\xed\x01" + raw["x"]
    else:
        data = b"\x80\x24" + bytes([2 + raw["y"][-1] % 2]) + raw["x"]
    n, text = int.from_bytes(data, "big"), ""
    while n:
        n, digit = divmod(n, 58)
        text = BASE58[digit] + text
    return "z" + text


def same(jwk, other):
    return all(other.get(k) == v for k, v in jwk.items())


def listed(doc, jwk):
    def fragment(method):
        return method["id"].split("#")[-1]

    methods = {fragment(m): m for m in doc.get("verificationMethod", [])}
    for entry in doc.get("assertionMethod", []):
        method = entry if isinstance(entry, dict) else methods.get(entry.split("#")[-1], {})
        if method.get("publicKeyMultibase") == multibase_of(jwk) or same(jwk, method.get("publicKeyJwk") or {}):
            return fragment(method)
    return None


def x5c_of(chain):
    with open(chain) as f:
        blocks = f.read().split("-----BEGIN CERTIFICATE-----")[1:]
    return ["".join(b.split("-----END CERTIFICATE-----")[0].split()) for b in blocks]


def add(path, jwk, kid=None, chain=None):
    keys = []
    if os.path.exists(path):
        with open(path) as f:
            keys = json.load(f)["keys"]
    entry = next((key for key in keys if same(jwk, key)), None)
    if not entry:
        used, n = {key["kid"] for key in keys}, 2
        while f"key-{n}" in used:
            n += 1
        kid = kid or f"key-{n}"
        if kid in used:
            sys.exit(f"{path} has another key as {kid}")
        entry = {"kid": kid, **jwk}
        keys.append(entry)
    if chain:
        entry["x5c"] = x5c_of(chain)
    with open(path, "w") as f:
        f.write(json.dumps({"keys": keys}, indent=2) + "\n")


def main():
    command, path, key, *more = sys.argv[1:]
    with open(key, "rb") as f:
        jwk = jwk_of(f.read())
    if command == "add":
        add(path, jwk, *more)
    elif command == "listed":
        with open(path) as f:
            fragment = listed(json.load(f), jwk)
        if not fragment:
            sys.exit(1)
        print(fragment)
    else:
        sys.exit(__doc__)


main()
