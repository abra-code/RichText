#!/usr/bin/env python3
"""Makes the Linux and the Windows icon from MarkdownViewer.icon; macOS uses the .icon itself.

Usage: python3 Preview/Icon/make_icons.py ICEDIT
  ICEDIT  the icedit script (https://github.com/abra-code/icedit), which writes the flat SVG for Linux
The Windows icon is made of pictures by Icon Composer, so this runs on a Mac with Xcode.
"""

import os
import struct
import subprocess
import sys
import tempfile

# Those that sips writes; Windows scales them for the sizes between.
SIZES = (16, 24, 32, 48, 64, 256)


def fail(message):
    sys.exit("make_icons: " + message)


def run(command):
    try:
        done = subprocess.run(command, capture_output=True, text=True)
    except OSError as error:
        fail("cannot run %s: %s" % (command[0], error))
    if done.returncode != 0:
        fail("%s failed (%d): %s" % (command[0], done.returncode, (done.stderr or done.stdout).strip()))
    return done


def joined(icons):
    """One .ico file of several that hold one picture each."""
    offset = 6 + 16 * len(icons)
    header, body = struct.pack("<HHH", 0, 1, len(icons)), b""
    for icon in icons:
        # The entry's first 8 bytes tell its size and colors.
        length, start = struct.unpack("<II", icon[14:22])
        header += icon[6:14] + struct.pack("<II", length, offset + len(body))
        body += icon[start:start + length]
    return header + body


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__.strip())
    here = os.path.dirname(os.path.abspath(__file__))
    preview = os.path.dirname(here)
    icon = os.path.join(here, "MarkdownViewer.icon")

    developer = run(["/usr/bin/xcode-select", "-p"]).stdout.strip()
    ictool = os.path.join(os.path.dirname(developer), "Applications", "Icon Composer.app", "Contents", "Executables", "ictool")
    if not os.path.isfile(ictool):
        fail("no Icon Composer in the selected Xcode (%s)" % ictool)

    linux = os.path.join(preview, "Linux", "Viewer", "data", "com.abracode.markdown-viewer.svg")
    done = run([sys.executable, sys.argv[1], "compose_linux", icon, "--output", linux])
    if done.stderr.strip():
        print(done.stderr.strip())

    icons = []
    with tempfile.TemporaryDirectory() as work:
        for size in SIZES:
            png = os.path.join(work, "%d.png" % size)
            run([ictool, icon, "--export-image", "--output-file", png, "--platform", "macOS", "--rendition", "Default",
                 "--width", str(size), "--height", str(size), "--scale", "1"])
            # Icon Composer writes 16 bits a color in Display P3; Windows wants 8 bits in sRGB.
            single = os.path.join(work, "%d.ico" % size)
            run(["/usr/bin/sips", "-m", "/System/Library/ColorSync/Profiles/sRGB Profile.icc", "-s", "format", "ico", png,
                 "--out", single])
            with open(single, "rb") as file:
                data = file.read()
            # 0 stands for 256.
            if data[:8] != struct.pack("<HHHBB", 0, 1, 1, size % 256, size % 256):
                fail("sips made no icon of %d pixels" % size)
            icons.append(data)
    windows = os.path.join(preview, "Windows", "MarkdownViewer.ico")
    with open(windows, "wb") as file:
        file.write(joined(icons))
    print("Wrote %s\nWrote %s" % (linux, windows))


if __name__ == "__main__":
    main()
