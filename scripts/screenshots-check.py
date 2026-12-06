"""Checks that scripts/screenshots.sh photographed the window while it was active.

A window in the background is drawn with grey traffic lights and faded controls; in the active window the close
button is red. Usage: python3 scripts/screenshots-check.py <folder>. Exits 1 and names the shots taken inactive.
"""
import pathlib
import struct
import sys
import zlib

# The centre of the close button, in pixels of a 2x capture without the shadow.
CLOSE_BUTTON = (51, 51)


def pixel(path, x, y):
    """The RGB value of one pixel of an 8-bit RGB or RGBA PNG, decoding only the rows above it."""
    data = path.read_bytes()
    position, idat, width, channels = 8, b"", 0, 4
    while position < len(data):
        length = struct.unpack(">I", data[position:position + 4])[0]
        kind, body = data[position + 4:position + 8], data[position + 8:position + 8 + length]
        if kind == b"IHDR":
            width, channels = struct.unpack(">I", body[:4])[0], 4 if body[9] == 6 else 3
        elif kind == b"IDAT":
            idat += body
        position += 12 + length
    stride = width * channels + 1
    rows = zlib.decompressobj().decompress(idat, stride * (y + 1))
    previous = bytearray(width * channels)
    for row in range(y + 1):
        kind, line = rows[row * stride], bytearray(rows[row * stride + 1:(row + 1) * stride])
        for i in range(len(line)):
            a = line[i - channels] if i >= channels else 0
            b = previous[i]
            c = previous[i - channels] if i >= channels else 0
            if kind == 1:
                line[i] = (line[i] + a) & 255
            elif kind == 2:
                line[i] = (line[i] + b) & 255
            elif kind == 3:
                line[i] = (line[i] + (a + b) // 2) & 255
            elif kind == 4:
                estimate = a + b - c
                nearest = min((abs(estimate - a), 0, a), (abs(estimate - b), 1, b), (abs(estimate - c), 2, c))[2]
                line[i] = (line[i] + nearest) & 255
        previous = line
    return tuple(previous[x * channels:x * channels + 3])


def main():
    shots = sorted(path for path in pathlib.Path(sys.argv[1]).glob("s*.png") if "-shadow-" not in path.name)
    inactive = [path for path in shots if (lambda red, green, blue: red - green < 60)(*pixel(path, *CLOSE_BUTTON))]
    for path in inactive:
        print(f"warning: {path} shows the window inactive; run scripts/screenshots.sh again and leave the Mac alone",
              file=sys.stderr)
    print(f"{len(shots) - len(inactive)} of {len(shots)} shots show the active window")
    sys.exit(1 if inactive or not shots else 0)


if __name__ == "__main__":
    main()
