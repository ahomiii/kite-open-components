"""Thin every Mach-O file under a folder to the given architectures (lipo), in place.

Usage: python3 -I scripts/thin-archs.py <folder> <arch> [<arch>…]

The Apple Silicon build of Kite contains only arm64 code and the Intel build only x86_64 code
(scripts/check-archs.sh checks it). Third-party parts arrive universal: Sparkle.framework and the
yt-dlp bundle (its PyInstaller launcher and the ~100 libraries of its Python in _internal/).

A PyInstaller launcher keeps its archive (the Python code, ~10 MB) appended after the last slice of
the universal file, inside that slice's __LINKEDIT. Thinning to an earlier slice drops it, so the
launcher would no longer start. In that case the archive is appended to the thin file again and its
__LINKEDIT and string table are extended over it, as PyInstaller itself does for a thin build
(PyInstaller.utils.osx.fix_exe_for_code_signing), so codesign accepts the file. The launcher finds
the archive by searching backwards from the end of its own file for the cookie, also past a code
signature. Every thinned file loses its signature's validity; the build re-signs all of them.

Fails (exit 1) when a file lacks one of the wanted architectures.
"""
import os
import struct
import subprocess
import sys
import tempfile

THIN = {b"\xcf\xfa\xed\xfe", b"\xce\xfa\xed\xfe", b"\xfe\xed\xfa\xcf", b"\xfe\xed\xfa\xce"}
FAT = {b"\xca\xfe\xba\xbe", b"\xca\xfe\xba\xbf"}
PYI_MAGIC = b"MEI\x0c\x0b\x0a\x0b\x0e"
PYI_COOKIE = struct.Struct("!8sIIii64s")  # magic, package length, TOC offset, TOC length, pyvers, pylib
LC_SEGMENT_64, LC_SYMTAB, LC_CODE_SIGNATURE = 0x19, 0x2, 0x1D


def fat_macho(path):
    with open(path, "rb") as f:
        head = f.read(8)
    # CAFEBABE is also a Java class file; there the next word is a version (>= 45), not a count.
    return head[:4] in FAT and len(head) == 8 and 0 < struct.unpack(">I", head[4:])[0] < 20


def archs_of(path):
    return subprocess.run(["lipo", "-archs", path], check=True, capture_output=True, text=True).stdout.split()


def pyinstaller_package(data):
    """The appended PyInstaller archive (package bytes up to and including its cookie), or None."""
    at = data.rfind(PYI_MAGIC)
    if at < 0 or at + PYI_COOKIE.size > len(data):
        return None
    length = PYI_COOKIE.unpack_from(data, at)[1]
    end = at + PYI_COOKIE.size
    if not 0 < length <= end:
        return None
    return data[end - length:end]


def reattach(path, package, arch):
    """Append a PyInstaller package to a thin 64-bit Mach-O and cover it with __LINKEDIT."""
    subprocess.run(["codesign", "--remove-signature", path], check=True, capture_output=True)
    data = bytearray(open(path, "rb").read())
    if data[:4] != b"\xcf\xfa\xed\xfe":
        sys.exit(f"error: {path}: expected a thin little-endian 64-bit Mach-O")
    ncmds = struct.unpack_from("<I", data, 16)[0]
    offset, linkedit, symtab = 32, None, None
    for _ in range(ncmds):
        cmd, size = struct.unpack_from("<II", data, offset)
        if cmd == LC_SEGMENT_64 and data[offset + 8:offset + 24].rstrip(b"\0") == b"__LINKEDIT":
            linkedit = offset
        elif cmd == LC_SYMTAB:
            symtab = offset
        elif cmd == LC_CODE_SIGNATURE:
            sys.exit(f"error: {path}: still has a code signature after codesign --remove-signature")
        offset += size
    if linkedit is None or symtab is None:
        sys.exit(f"error: {path}: no __LINKEDIT segment or symbol table")
    fileoff, filesize = struct.unpack_from("<QQ", data, linkedit + 40)
    stroff, strsize = struct.unpack_from("<II", data, symtab + 16)
    if fileoff + filesize != len(data) or stroff + strsize != len(data):
        sys.exit(f"error: {path}: the string table does not end the file; cannot append the archive")
    data += package
    filesize = len(data) - fileoff
    page = 0x4000 if arch == "arm64" else 0x1000
    struct.pack_into("<II", data, symtab + 16, stroff, len(data) - stroff)
    struct.pack_into("<QQQ", data, linkedit + 32, -(-filesize // page) * page, fileoff, filesize)
    with open(path, "wb") as f:
        f.write(data)


def thin(path, wanted):
    have = archs_of(path)
    missing = [a for a in wanted if a not in have]
    if missing:
        sys.exit(f"error: {path} has {' '.join(have)}, not {' '.join(missing)}")
    if sorted(have) == sorted(wanted):
        return False
    with open(path, "rb") as f:
        original = f.read()
    package = pyinstaller_package(original)
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path), prefix=".thin-")
    os.close(fd)
    try:
        if len(wanted) == 1:
            subprocess.run(["lipo", "-thin", wanted[0], path, "-output", tmp], check=True)
        else:
            extract = [arg for a in wanted for arg in ("-extract", a)]
            subprocess.run(["lipo", path, *extract, "-output", tmp], check=True)
        if package is not None and pyinstaller_package(open(tmp, "rb").read()) != package:
            if len(wanted) != 1:
                sys.exit(f"error: {path}: PyInstaller archive lost while extracting {' '.join(wanted)}")
            reattach(tmp, package, wanted[0])
            if pyinstaller_package(open(tmp, "rb").read()) != package:
                sys.exit(f"error: {path}: PyInstaller archive did not survive thinning")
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
