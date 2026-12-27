"""Prova: sull'iPhone del simulatore apre Impostazioni › General › CarPlay e cerca la scelta dei widget.
Legge le scritte della finestra dell'iPhone sullo schermo del Mac (screencapture + tesseract) e clicca
con cliclick. Fotografa ogni passo in $RUNNER_TEMP/foto/i<N>-<nome>.png e stampa le scritte che vede.

Uso: widget_iphone.py UDID"""
import os, subprocess, sys, time

udid = sys.argv[1]
cartella = os.path.join(os.environ.get("RUNNER_TEMP", "/tmp"), "foto")
passo = 0


def sh(*a):
    try:
        return subprocess.run(a, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True, errors="replace").stdout.strip()
    except FileNotFoundError:
        print("programma mancante:", a[0])
        return ""


def finestra():
    s = sh("osascript", "-e", '''tell application "System Events" to tell process "Simulator"
      repeat with w in windows
        if name of w does not contain "CarPlay" and (item 2 of (size of w as list)) > 500 then
          set p to position of w
          set s to size of w
          return ((item 1 of p) as text) & "," & ((item 2 of p) as text) & "," & ((item 1 of s) as text) & "," & ((item 2 of s) as text)
        end if
      end repeat
    end tell''')
    return [int(float(v)) for v in s.split(",")] if s.count(",") == 3 else None


def foto(nome):
    global passo
    passo += 1
    time.sleep(2)
    subprocess.run(["xcrun", "simctl", "io", udid, "screenshot", f"{cartella}/i{passo}-{nome}.png"], capture_output=True)
    print("foto", f"i{passo}-{nome}")


def parole():
    """Scritte nella finestra dell'iPhone, con il centro in coordinate dello schermo del Mac."""
    x, y, w, h = FIN
    subprocess.run(["screencapture", "-x", "-R", f"{x},{y},{w},{h}", "/tmp/iphone.png"])
    tsv = sh("tesseract", "/tmp/iphone.png", "stdout", "--psm", "11", "tsv")
    from PIL import Image
    scala = Image.open("/tmp/iphone.png").size[0] / w
    out = []
    for riga in tsv.splitlines()[1:]:
        c = riga.split("\t")
        if len(c) == 12 and c[11].strip() and float(c[10]) > 40:
            l, t, ww, hh = (int(v) for v in c[6:10])
            out.append((c[11].strip(), x + (l + ww / 2) / scala, y + (t + hh / 2) / scala))
    return out


def tocca(*nomi):
    for testo, sx, sy in parole():
        if any(testo.lower() == n.lower() for n in nomi):
            subprocess.run(["cliclick", f"c:{sx:.0f},{sy:.0f}"])
            print("tocco", repr(testo), int(sx), int(sy))
            time.sleep(2)
            return True
    print("non trovato:", nomi)
    return False


def elenco(titolo):
    print(titolo, " ".join(p[0] for p in parole()))


def scorri_su():
    x, y, w, h = FIN
    cx = x + w // 2
    subprocess.run(["cliclick", f"dd:{cx},{y + int(h * 0.75)}", "w:100", f"m:{cx},{y + int(h * 0.5)}", "w:100",
                    f"m:{cx},{y + int(h * 0.3)}", "w:100", f"du:{cx},{y + int(h * 0.3)}"])
    time.sleep(1)


subprocess.run(["xcrun", "simctl", "terminate", udid, "com.apple.Preferences"], capture_output=True)
subprocess.run(["xcrun", "simctl", "launch", udid, "com.apple.Preferences"], capture_output=True)
time.sleep(4)
sh("osascript", "-e", 'tell application "Simulator" to activate')
# sposta la finestra dell'iPhone tutta a sinistra, così la finestra CarPlay non la copre
sh("osascript", "-e", '''tell application "System Events" to tell process "Simulator"
  repeat with w in windows
    if name of w does not contain "CarPlay" and (item 2 of (size of w as list)) > 500 then set position of w to {0, 30}
  end repeat
end tell''')
time.sleep(1)
FIN = finestra()
print("Finestra iPhone:", FIN)
if not FIN:
    sys.exit("finestra dell'iPhone non trovata")
elenco("Impostazioni:")
tocca("General")
foto("general")
elenco("General:")
if not tocca("CarPlay"):
    scorri_su()
    tocca("CarPlay")
foto("carplay")
elenco("CarPlay:")
# la macchina del simulatore: la riga sotto «MY CARS» / «OTHER CARS», se c'è
ps = parole()
for i, (t, _, _) in enumerate(ps):
    if t.upper() in ("CARS", "AUTO") and i + 1 < len(ps):
        print("provo la riga", ps[i + 1][0])
        subprocess.run(["cliclick", f"c:{ps[i + 1][1]:.0f},{ps[i + 1][2]:.0f}"])
        time.sleep(2)
        break
foto("auto")
elenco("Auto:")
for _ in range(3):
    if tocca("Widgets", "Widget"):
        break
    scorri_su()
foto("widget")
elenco("Widget:")
if not tocca("Qui", "Distributore"):
    tocca("Add", "Edit", "+")
    foto("aggiungi")
    elenco("Aggiungi:")
    tocca("Qui", "Distributore")
foto("qui-car")
elenco("Qui Car:")
tocca("Add", "Done")
foto("fine")
elenco("Fine:")
