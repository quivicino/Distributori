"""Coordinate dello schermo del Mac per un punto della schermata CarPlay dato in frazioni (0-1).

Uso: tocca.py fx fy "x,y,larghezza,altezza della finestra CarPlay"  ->  stampa "x y"."""
import sys

fx, fy = float(sys.argv[1]), float(sys.argv[2])
wx, wy, ww, wh = [float(v) for v in sys.argv[3].split(",")]
barra = 28  # barra del titolo della finestra (come tocca_icona.py)
print(f"{wx + fx * ww:.0f} {wy + barra + fy * (wh - barra):.0f}")
