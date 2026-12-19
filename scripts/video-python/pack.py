"""Pack the Python modules of yt-dlp's official macOS program into one compressed file.

Usage, with the Python that build.sh just built (the code format belongs to that version):
  pack.py <unpacked yt-dlp_macos.zip> <boot.py> <core-modules.txt> <output>

The official program keeps its modules, already compiled, in two places: the PyInstaller archive at
the end of its launcher (yt-dlp, its dependencies, part of the standard library) and
_internal/base_library.zip (the rest). Their code is taken over unchanged; only modules that Kite's
calls can't reach (DROP) and the column numbers for tracebacks are left out.

Modules are compressed in groups (zstd). The ones every run imports form one group (core-modules.txt:
what a call for a plain .mp4 address has in sys.modules at its end, which a plugin with an atexit hook
can print; a stale list only costs speed). The others, mostly the ~970 site extractors of which a run
needs one or two, are grouped by name in pieces that unpack in about a millisecond. The tables of
compiled regular expressions (record_patterns) follow.
"""
import marshal
import re
import struct
import sys
import types
import warnings
import zipfile
import zlib
from array import array
from compression import zstd

# Left out: what yt-dlp runs without (each is optional for it) and Kite never asks for.
DROP = re.compile(r"""^(
    mutagen                       # writes cover art and tags into files (--embed-thumbnail)
  | sqlite3                       # reads cookies from other browsers (--cookies-from-browser)
  | multiprocessing | xmlrpc      # no second Python process
  | charset_normalizer            # replaced below
  | pydoc.* | pdb | bdb | doctest | unittest | lib2to3 | idlelib | turtle.* | tkinter | ensurepip | venv
  | cffi\.(recompiler|vengine_.*|verifier|setuptools_ext|ffiplatform|pkgconfig|_cffi_.*|_shimmed_dist_utils|cffi_opcode)  # build tools
)(\.|$)""", re.X)

# requests refuses to be imported without a text encoding detector, but only uses it for
# Response.text, which yt-dlp never reads: no need to load detector tables on every start.
CHARSET = """
__version__ = "3.5.2"
def detect(data):
    return {"encoding": "utf-8", "confidence": 0.0, "language": ""}
"""

RAW = ["encodings", "encodings.aliases", "encodings.utf_8", "encodings.ascii", "encodings.latin_1"]  # needed before boot.py runs
GROUP = 1 << 20


def lines_only(table):
    """A code object's position table with line numbers only, as Python writes it with -X no_debug_ranges:
    the columns are a quarter of the compressed size and only mark the spot in printed tracebacks."""
    out, at = bytearray(), 0

    def number():
        nonlocal at
        value, shift = 0, 0
        while True:
            byte = table[at]
            at += 1
            value |= (byte & 63) << shift
            shift += 6
            if not byte & 64:
                return value

    while at < len(table):
        first = table[at]
        at += 1
        kind, delta = first >> 3 & 15, 0  # delta in the table's own form: the sign is the lowest bit
        if kind < 10:
            at += 1
        elif kind < 13:
            delta = (kind - 10) << 1
            at += 2
        elif kind < 15:
            delta = number()
            if kind == 14:
                number(), number(), number()
        out.append(0x80 | (13 if kind < 15 else 15) << 3 | first & 7)
        if kind < 15:
            while delta >= 64:
                out.append(64 | delta & 63)
                delta >>= 6
            out.append(delta)
    return bytes(out)


def slim(code):
    slimmed = code.replace(co_linetable=lines_only(code.co_linetable), co_consts=tuple(
        slim(value) if isinstance(value, types.CodeType) else value for value in code.co_consts))
    if [place[0] for place in slimmed.co_positions()] != [place[0] for place in code.co_positions()]:
        sys.exit(f"error: lost the line numbers of {code.co_qualname}")
    return slimmed


def launcher_modules(path):
    """{name: (code bytes, is package)} of the PyInstaller archive appended to the launcher."""
    data = open(path, "rb").read()
    cookie = struct.Struct("!8sIIii64s")
    at = data.rfind(b"MEI\x0c\x0b\x0a\x0b\x0e")
    _, length, toc, toc_length, version, _ = cookie.unpack_from(data, at)
    if version != sys.version_info[0] * 100 + sys.version_info[1]:
        sys.exit(f"error: yt-dlp was built for Python {version}, this is {sys.version}")
    base = at + cookie.size - length
    position, end = base + toc, base + toc + toc_length
    modules, archive = {}, None
    while position < end:
        size, offset, packed, _, compressed, kind = struct.unpack_from("!IIIIBc", data, position)
        name = data[position + 18:position + size].rstrip(b"\0").decode()
        content = data[base + offset:base + offset + packed]
        if kind == b"z":
            archive = content
        elif kind == b"m" and not name.startswith("pyimod"):  # what PyInstaller's own importer needs
            modules[name] = (zlib.decompress(content) if compressed else content, False)
        position += size
    if not archive:
        sys.exit("error: no module archive in the yt-dlp launcher")
    index = marshal.loads(archive[struct.unpack_from("!i", archive, 8)[0]:])
    for name, (kind, offset, packed) in dict(index).items():
        if kind in (0, 1):  # module, package; 3 is a namespace package
            modules[name] = (zlib.decompress(archive[offset:offset + packed]), kind == 1)
    return modules


def library_modules(path):
    modules = {}
    with zipfile.ZipFile(path) as archive:
        for entry in archive.namelist():
            if entry.endswith(".pyc"):
                name = entry[:-4].replace("/", ".")
                package = name.endswith(".__init__")
                modules[name.removesuffix(".__init__")] = (archive.read(entry)[16:], package)
    return modules


def compiled(source, name):
    return marshal.dumps(compile(source, f"{name}.py", "exec", dont_inherit=True))


def record_patterns(boot_source, home, unpack, index):
    """The regular expressions yt-dlp compiles, as _sre.compile's arguments, in three tables: while it
    starts, to find the extractor for an address, and to look for embedded players in a page.

    Compiling them is most of a call's time (~0.3 s for the ~1,900 address patterns, every time), as
    Python's compiler is itself written in Python. This runs the packed modules here, with boot.py's own
    importer, and keeps what the compiler makes; boot.py hands it straight to the matching engine.
    """
    import re._compiler as compiler
    tables = [{}, {}, {}]
    stage, original, engine = 0, compiler.compile, compiler._sre

    def record(pattern, flags=0):
        made = []
        shim = types.SimpleNamespace(**{name: getattr(engine, name) for name in dir(engine) if not name.startswith("__")})
        shim.compile = lambda *arguments: made.append(arguments) or engine.compile(*arguments)
        compiler._sre = shim
        try:
            with warnings.catch_warnings(record=True) as raised:
                warnings.simplefilter("always")
                result = original(pattern, flags)
        finally:
            compiler._sre = engine
        if type(pattern) in (str, bytes) and not raised and not any((pattern, flags) in table for table in tables):
            _, final, code, groups, names, order = made[0]
            tables[stage][pattern, int(flags)] = (int(final), array("I", map(int, code)).tobytes(), groups, dict(names), order)
        return result

    kitepack = types.ModuleType("_kitepack")
    kitepack.index, kitepack.unpack = lambda: index, unpack
    sys.modules["_kitepack"] = kitepack
    sys.path.insert(0, home)
    compiler.compile = record
    try:
        boot = types.ModuleType("_kite_boot")
        exec(compile(boot_source, "boot", "exec"), boot.__dict__)
        sys.frozen, sys._MEIPASS = True, home
        sys.meta_path.insert(0, boot.Loader)
        import yt_dlp
        extractors = yt_dlp.extractor.gen_extractor_classes()
        stage = 1
        for extractor in extractors:
            extractor.suitable("https://example.com/")
        stage = 2
        for extractor in extractors:
            for pattern in getattr(extractor.real_class, "_EMBED_REGEX", ()):
                re.compile(pattern)
    finally:
        compiler.compile = original
    return tables


def main():
    tools, boot, core_list, output = sys.argv[1:]
    modules = library_modules(f"{tools}/_internal/base_library.zip") | launcher_modules(f"{tools}/yt-dlp")
    modules = {name: entry for name, entry in modules.items() if not DROP.match(name)}
    modules = {name: (marshal.dumps(slim(marshal.loads(code))), package) for name, (code, package) in modules.items()}
    modules["charset_normalizer"] = (compiled(CHARSET, "charset_normalizer"), False)
    raw = [(name, *modules.pop(name)) for name in RAW]
    raw.append(("_kite_boot", compiled(open(boot).read(), "boot"), False))

    core = [name for name in open(core_list).read().split() if name in modules]
    chunks, rest, size = [core], [], 0
    for name in sorted(modules.keys() - set(core)):
        length = len(modules[name][0])
        if rest and size + length > GROUP:
            chunks.append(rest)
            rest, size = [], 0
        rest.append(name)
        size += length
    chunks.append(rest)

    def pack(data):
        return zstd.compress(bytes(data), options={
            zstd.CompressionParameter.compression_level: 22, zstd.CompressionParameter.window_log: 24,
            zstd.CompressionParameter.checksum_flag: 1})

    head = 24 + 60 * len(raw)
    blob, table = bytearray(), []
    for name, code, package in raw:
        blob += b"\0" * (-len(blob) % 16)
        table.append(struct.pack("<48sIII", name.encode(), package, head + len(blob), len(code)))
        blob += code
    groups, index = [], {}
    for number, names in enumerate(chunks):
        data = bytearray()
        for name in names:
            code, package = modules[name]
            index[name] = (number, len(data), len(code), package)
            data += code
        packed = pack(data)
        groups.append((head + len(blob), len(packed), len(data)))
        blob += packed
    tables = record_patterns(open(boot).read(), f"{tools}/_internal", lambda offset, length, size:
                             zstd.decompress(blob[offset - head:offset - head + length]), marshal.dumps((groups, [], index)))
    patterns = []
    for compiled_patterns in tables:
        data = marshal.dumps(compiled_patterns)
        packed = pack(data)
        patterns.append((head + len(blob), len(packed), len(data)))
        blob += packed
    index = marshal.dumps((groups, patterns, index))
    with open(output, "wb") as file:
        file.write(struct.pack("<8sIIII", b"KITEPYM1", len(raw), head + len(blob), len(index), 0))
        file.write(b"".join(table))
        file.write(blob)
        file.write(index)
    print(f"Packed {len(modules)} modules in {len(groups)} groups: {sum(g[2] for g in groups)} -> {sum(g[1] for g in groups)} bytes; "
          f"{[len(table) for table in tables]} patterns: {sum(p[2] for p in patterns)} -> {sum(p[1] for p in patterns)} bytes")


if __name__ == "__main__":
    main()
