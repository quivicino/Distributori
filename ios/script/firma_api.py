#!/usr/bin/env python3
"""Certificato di distribuzione e profilo con CarPlay, creati al volo con la chiave API di App Store Connect.

Lo usa ios/script/testflight.sh quando si chiede CarPlay e nei secret non ci sono certificato e profilo:
così non serve preparare niente a mano. Solo libreria standard di Python più openssl.

  firma_api.py crea <cartella>     crea chiave, certificato (.p12) e profilo App Store in <cartella>
  firma_api.py elimina <cartella>  cancella il profilo e revoca il certificato creati da "crea"

La revoca a fine lavoro non tocca le build già caricate su TestFlight o sull'App Store:
serve solo a non accumulare certificati (Apple ne permette pochi per account).

Variabili d'ambiente: ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_P8, BUNDLE_ID.
"""
import base64, json, os, subprocess, sys, time, urllib.error, urllib.request, uuid

API = "https://api.appstoreconnect.apple.com/v1"


def b64url(dati: bytes) -> str:
    return base64.urlsafe_b64encode(dati).rstrip(b"=").decode()


def der_a_rs(der: bytes) -> bytes:
    """Firma ECDSA da DER (come la scrive openssl) a r||s di 32+32 byte (come la vuole JWT ES256)."""
    assert der[0] == 0x30
    i = 2 if der[1] < 0x80 else 2 + (der[1] & 0x7F)
    numeri = []
    for _ in range(2):
        assert der[i] == 0x02
        lung = der[i + 1]
        numeri.append(der[i + 2:i + 2 + lung].lstrip(b"\x00").rjust(32, b"\x00"))
        i += 2 + lung
    return numeri[0] + numeri[1]


def gettone(cartella: str) -> str:
    chiave = os.path.join(cartella, "asc.p8")
    with open(chiave, "w") as f:
        f.write(os.environ["ASC_KEY_P8"].strip() + "\n")
    testa = {"alg": "ES256", "kid": os.environ["ASC_KEY_ID"], "typ": "JWT"}
    ora = int(time.time())
    corpo = {"iss": os.environ["ASC_ISSUER_ID"], "iat": ora, "exp": ora + 1000, "aud": "appstoreconnect-v1"}
    da_firmare = (b64url(json.dumps(testa).encode()) + "." + b64url(json.dumps(corpo).encode())).encode()
    der = subprocess.run(["openssl", "dgst", "-sha256", "-sign", chiave], input=da_firmare,
                         capture_output=True, check=True).stdout
    os.remove(chiave)
    return da_firmare.decode() + "." + b64url(der_a_rs(der))


def chiama(metodo: str, percorso: str, gett: str, dati=None):
    corpo = json.dumps(dati).encode() if dati is not None else None
    rich = urllib.request.Request(API + percorso, data=corpo, method=metodo,
                                  headers={"Authorization": "Bearer " + gett, "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(rich, timeout=60) as r:
            testo = r.read()
            return json.loads(testo) if testo else {}
    except urllib.error.HTTPError as e:
        dettaglio = e.read().decode(errors="replace")
        print(f"::error::App Store Connect ha risposto {e.code} a {metodo} {percorso}: {dettaglio}")
        raise SystemExit(1)


def crea(cartella: str) -> None:
    os.makedirs(cartella, exist_ok=True)
    gett = gettone(cartella)
    chiave = os.path.join(cartella, "distribuzione.key")
    csr = os.path.join(cartella, "distribuzione.csr")
    subprocess.run(["openssl", "req", "-new", "-newkey", "rsa:2048", "-nodes", "-keyout", chiave,
                    "-out", csr, "-subj", "/CN=Qui Car CI/C=IT"], check=True, capture_output=True)
    testo_csr = open(csr).read()
    contenuto = "".join(r for r in testo_csr.splitlines() if "-----" not in r)

    cert = chiama("POST", "/certificates", gett, {"data": {"type": "certificates", "attributes": {
        "certificateType": "DISTRIBUTION", "csrContent": contenuto}}})["data"]
    open(os.path.join(cartella, "certificato.id"), "w").write(cert["id"])
    der = base64.b64decode(cert["attributes"]["certificateContent"])
    open(os.path.join(cartella, "distribuzione.cer"), "wb").write(der)
    print(f"Certificato creato: {cert['attributes'].get('name')} (scade {cert['attributes'].get('expirationDate')})")

    pem = os.path.join(cartella, "distribuzione.pem")
    subprocess.run(["openssl", "x509", "-inform", "DER", "-in", os.path.join(cartella, "distribuzione.cer"),
                    "-out", pem], check=True)
    parola = uuid.uuid4().hex
    p12 = os.path.join(cartella, "certificato.p12")
    comando = ["openssl", "pkcs12", "-export", "-inkey", chiave, "-in", pem, "-out", p12, "-passout", "pass:" + parola]
    # openssl 3 usa cifrature che il portachiavi del Mac non legge: si chiede quella vecchia
    if b"OpenSSL 3" in subprocess.run(["openssl", "version"], capture_output=True).stdout:
        comando.insert(3, "-legacy")
    subprocess.run(comando, check=True)
    open(os.path.join(cartella, "certificato.password"), "w").write(parola)

    bundle = os.environ.get("BUNDLE_ID", "it.quivicino.distributori")
    trovati = chiama("GET", f"/bundleIds?filter[identifier]={bundle}&limit=5", gett)["data"]
    trovati = [b for b in trovati if b["attributes"]["identifier"] == bundle]
    if not trovati:
        print(f"::error::App ID {bundle} non trovato in App Store Connect")
        raise SystemExit(1)
    prof = chiama("POST", "/profiles", gett, {"data": {"type": "profiles",
        "attributes": {"name": f"Qui Car CarPlay CI {int(time.time())}", "profileType": "IOS_APP_STORE"},
        "relationships": {
            "bundleId": {"data": {"type": "bundleIds", "id": trovati[0]["id"]}},
            "certificates": {"data": [{"type": "certificates", "id": cert["id"]}]}}}})["data"]
    open(os.path.join(cartella, "profilo.id"), "w").write(prof["id"])
    open(os.path.join(cartella, "profilo.mobileprovision"), "wb").write(
        base64.b64decode(prof["attributes"]["profileContent"]))
    print(f"Profilo creato: {prof['attributes']['name']}")
    for f in (chiave, csr):
        os.remove(f)


def elimina(cartella: str) -> None:
    id_prof = os.path.join(cartella, "profilo.id")
    id_cert = os.path.join(cartella, "certificato.id")
    if not (os.path.exists(id_prof) or os.path.exists(id_cert)):
        return
    gett = gettone(cartella)
    if os.path.exists(id_prof):
        chiama("DELETE", "/profiles/" + open(id_prof).read().strip(), gett)
        print("Profilo temporaneo cancellato")
    if os.path.exists(id_cert):
        chiama("DELETE", "/certificates/" + open(id_cert).read().strip(), gett)
        print("Certificato temporaneo revocato (le build caricate restano valide)")


if __name__ == "__main__":
    azione, cartella = sys.argv[1], sys.argv[2]
    {"crea": crea, "elimina": elimina}[azione](cartella)
