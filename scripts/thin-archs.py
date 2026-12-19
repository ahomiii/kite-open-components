"""Thin every Mach-O file under a folder to the given architectures (lipo), in place.

Usage: python3 -I scripts/thin-archs.py <folder> <arch> [<arch>…]

The Apple Silicon build of Kite contains only arm64 code and the Intel build only x86_64 code
(scripts/check-archs.sh checks it). Third-party parts arrive universal: Sparkle.framework and
the library of curl_cffi that yt-dlp uses.

Every thinned file loses its signature's validity; the build re-signs all of them.

Fails (exit 1) when a file lacks one of the wanted architectures.
"""
import os
import struct
import subprocess
import sys
import tempfile

THIN = {b"\xcf\xfa\xed\xfe", b"\xce\xfa\xed\xfe", b"\xfe\xed\xfa\xcf", b"\xfe\xed\xfa\xce"}
FAT = {b"\xca\xfe\xba\xbe", b"\xca\xfe\xba\xbf"}


def fat_macho(path):
    with open(path, "rb") as f:
        head = f.read(8)
    # CAFEBABE is also a Java class file; there the next word is a version (>= 45), not a count.
    return head[:4] in FAT and len(head) == 8 and 0 < struct.unpack(">I", head[4:])[0] < 20


def archs_of(path):
    return subprocess.run(["lipo", "-archs", path], check=True, capture_output=True, text=True).stdout.split()


def thin(path, wanted):
    have = archs_of(path)
    missing = [a for a in wanted if a not in have]
    if missing:
        sys.exit(f"error: {path} has {' '.join(have)}, not {' '.join(missing)}")
    if sorted(have) == sorted(wanted):
        return False
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path), prefix=".thin-")
    os.close(fd)
    try:
        if len(wanted) == 1:
            subprocess.run(["lipo", "-thin", wanted[0], path, "-output", tmp], check=True)
        else:
            extract = [arg for a in wanted for arg in ("-extract", a)]
            subprocess.run(["lipo", path, *extract, "-output", tmp], check=True)
        os.chmod(tmp, os.stat(path).st_mode & 0o7777)
        os.replace(tmp, path)
    finally:
        if os.path.exists(tmp):
            os.unlink(tmp)
    return True


def main():
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    folder, wanted = sys.argv[1], sys.argv[2:]
    thinned = 0
    for root, dirs, files in os.walk(folder):
        dirs.sort()
        for name in sorted(files):
            path = os.path.join(root, name)
            if not os.path.islink(path) and os.path.isfile(path) and fat_macho(path):
                thinned += thin(path, wanted)
    print(f"Thinned {thinned} Mach-O file(s) in {folder} to {' '.join(wanted)}")


if __name__ == "__main__":
    main()
