"""Prova: sull'iPhone del simulatore apre Impostazioni › Generali › CarPlay e cerca la scelta dei widget.
Usa idb (tocchi e albero di accessibilità). Fotografa ogni passo in $RUNNER_TEMP/foto/i<N>-<nome>.png
e stampa le etichette che vede, per capire il percorso.

Uso: widget_iphone.py UDID"""
import json, os, subprocess, sys, time

udid = sys.argv[1]
cartella = os.path.join(os.environ.get("RUNNER_TEMP", "/tmp"), "foto")
passo = 0


def idb(*args):
    r = subprocess.run(["idb", *args, "--udid", udid], capture_output=True, text=True, timeout=60)
    if r.returncode:
        print("idb", args[:2], "errore:", r.stderr.strip()[:300])
    return r.stdout


def foto(nome):
    global passo
    passo += 1
    time.sleep(2)
    subprocess.run(["xcrun", "simctl", "io", udid, "screenshot", f"{cartella}/i{passo}-{nome}.png"], capture_output=True)
    print("foto", f"i{passo}-{nome}")


def elementi():
    try:
        return json.loads(idb("ui", "describe-all", "--json") or "[]")
    except json.JSONDecodeError:
        return []


def etichette():
    return [e.get("AXLabel") or e.get("title") for e in elementi() if e.get("AXLabel") or e.get("title")]


def tocca(*nomi, contiene=False):
    for e in elementi():
        t = (e.get("AXLabel") or e.get("title") or "").strip()
        if e.get("frame", {}).get("y", 0) < 60:   # barra di stato (es. «◀ Qui Car»)
            continue
        if any((n.lower() in t.lower()) if contiene else (t.lower() == n.lower()) for n in nomi):
            f = e["frame"]
            x, y = f["x"] + f["width"] / 2, f["y"] + f["height"] / 2
            idb("ui", "tap", str(int(x)), str(int(y)))
            print("tocco", repr(t), int(x), int(y))
            return True
    print("non trovato:", nomi)
    return False


def scorri_su():
    idb("ui", "swipe", "200", "700", "200", "250", "--duration", "0.4")


subprocess.run(["xcrun", "simctl", "terminate", udid, "com.apple.Preferences"], capture_output=True)
subprocess.run(["xcrun", "simctl", "launch", udid, "com.apple.Preferences"], capture_output=True)
time.sleep(4)
print("Impostazioni:", etichette())
tocca("General", "Generali")
foto("generali")
print("Generali:", etichette())
if not tocca("CarPlay"):
    scorri_su()
    tocca("CarPlay")
foto("carplay")
print("CarPlay:", etichette())
# la macchina (nel simulatore ha un nome suo): la prima riga che non è un titolo noto
noti = {"general", "generali", "carplay", "back", "my cars", "le mie auto", "other cars", "altre auto"}
for e in elementi():
    t = (e.get("AXLabel") or "").strip()
    if t and t.lower() not in noti and e.get("type") in ("Cell", "Button", "StaticText") and e["frame"]["y"] > 150:
        print("provo la riga", repr(t))
        tocca(t)
        break
foto("auto")
print("Auto:", etichette())
for _ in range(2):
    if tocca("Widgets", "Widget", contiene=True):
        break
    scorri_su()
foto("widget")
print("Widget:", etichette())
# se c'è Qui Car (o il nostro widget) in elenco, prova ad aggiungerlo
if not tocca("Distributore più economico", "Qui Car", contiene=True):
    tocca("Add Widget", "Aggiungi widget", "Edit", "Modifica", contiene=True)
    foto("aggiungi")
    print("Aggiungi:", etichette())
    tocca("Qui Car", "Distributore più economico", contiene=True)
foto("qui-car")
print("Qui Car:", etichette())
tocca("Add Widget", "Aggiungi widget", "Done", "Fine", contiene=True)
foto("fine")
print("Fine:", etichette())
