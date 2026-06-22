#!/usr/bin/env python3
"""
Генератор тестовых SMPTE-подобных color bars 800x600x24bit packed RGB
для bare-metal проверки HDMI pipeline через JTAG.

Формат в DDR (как ожидает VDMA + v_axi4s_vid_out):
  - packed pixel: 3 байта в порядке R, G, B (RGB888, LSB-first в AXIS tdata)
  - line stride = WIDTH * 3 = 2400 байт
  - всего      = 2400 * 600 = 1 440 000 байт

Использование:
  ./gen_colorbars.py  ->  colorbars.raw  (в той же папке)
"""
import os

WIDTH = 800
HEIGHT = 600

BARS = [
    (0xC0, 0xC0, 0xC0),  # white  (75% gray)
    (0xC0, 0xC0, 0x00),  # yellow
    (0x00, 0xC0, 0xC0),  # cyan
    (0x00, 0xC0, 0x00),  # green
    (0xC0, 0x00, 0xC0),  # magenta
    (0xC0, 0x00, 0x00),  # red
    (0x00, 0x00, 0xC0),  # blue
    (0x00, 0x00, 0x00),  # black
]

def main():
    out_path = os.path.join(os.path.dirname(os.path.abspath(__file__)),
                            "colorbars.raw")
    bar_w = WIDTH // len(BARS)
    line = bytearray()
    for x in range(WIDTH):
        idx = min(x // bar_w, len(BARS) - 1)
        r, g, b = BARS[idx]
        line += bytes((r, g, b))
    with open(out_path, "wb") as f:
        for _ in range(HEIGHT):
            f.write(line)
    print(f"OK: {out_path} ({len(line)*HEIGHT} bytes, {WIDTH}x{HEIGHT} packed RGB)")

if __name__ == "__main__":
    main()
