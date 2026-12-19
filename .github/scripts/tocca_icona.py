"""Trova l'icona di Qui Car nella foto della schermata CarPlay del simulatore e stampa
le coordinate dello schermo del Mac dove cliccare: "x y".

Uso: tocca_icona.py foto_carplay.png icona.png "x,y,larghezza,altezza della finestra CarPlay"
Senza la finestra stampa le coordinate nella foto (per controllo)."""
import sys
import cv2
import numpy as np

foto = cv2.imread(sys.argv[1])
icona = cv2.imread(sys.argv[2])
if foto is None or icona is None:
    sys.exit("foto o icona mancante")

migliore = None
for lato in range(40, 260, 4):
    modello = cv2.resize(icona, (lato, lato), interpolation=cv2.INTER_AREA)
    if lato >= min(foto.shape[:2]):
        break
    r = cv2.matchTemplate(foto, modello, cv2.TM_CCOEFF_NORMED)
    _, valore, _, punto = cv2.minMaxLoc(r)
    if migliore is None or valore > migliore[0]:
        migliore = (valore, punto, lato)

valore, (px, py), lato = migliore
cx, cy = px + lato / 2, py + lato / 2
print(f"icona trovata: somiglianza {valore:.2f}, centro {cx:.0f},{cy:.0f} nella foto {foto.shape[1]}x{foto.shape[0]}", file=sys.stderr)
if valore < 0.5:
    sys.exit("icona non trovata")

if len(sys.argv) > 3 and sys.argv[3].count(",") == 3:
    wx, wy, ww, wh = [float(v) for v in sys.argv[3].split(",")]
    barra = 28  # barra del titolo della finestra
    sx = wx + cx * ww / foto.shape[1]
    sy = wy + barra + cy * (wh - barra) / foto.shape[0]
    print(f"{sx:.0f} {sy:.0f}")
else:
    print(f"{cx:.0f} {cy:.0f}")
