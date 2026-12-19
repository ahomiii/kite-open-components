"""First Python code of Kite's yt-dlp (frozen as `_kite_boot`): imports every module from the
compressed section of the program, then runs yt-dlp's command line.

Modules look to each other as they did in yt-dlp's official macOS program (PyInstaller): `__file__`
and `__path__` point into `_internal`, `sys.frozen` and `sys._MEIPASS` are set.
"""
import sys
import _kitepack
from _frozen_importlib import ModuleSpec
from marshal import loads

# Modules that yt-dlp imports at start but only uses for a few sites: their code runs when something
# reads an attribute (importlib's LazyLoader). Their C code is part of this program.
LAZY = frozenset({
    "Cryptodome.Cipher.AES", "Cryptodome.Cipher.PKCS1_OAEP", "Cryptodome.Cipher.Blowfish",
    "Cryptodome.Cipher.PKCS1_v1_5", "Cryptodome.Hash.CMAC", "Cryptodome.Hash.SHA1",
    "Cryptodome.PublicKey.RSA",
})
home = sys.path[0]
# [(offset, packed, size)] of the module groups, the same of the pattern tables,
# {name: (group, start, size, is package)}
groups, tables, modules = loads(_kitepack.index())
unpacked = {}
patterns = {}


def code_of(name):
    group, start, size, _ = modules[name]
    data = unpacked.get(group)
    if data is None:
        data = unpacked[group] = memoryview(_kitepack.unpack(*groups[group]))
    return loads(data[start:start + size])


class Loader:
    """The finder and loader of the packed modules."""

    @staticmethod
    def find_spec(name, path=None, target=None):
        entry = modules.get(name)
        if entry is None:
            return None
        loader = Loader
        if name in LAZY:
            from importlib.util import LazyLoader
            loader = LazyLoader(Loader)
        base = home + "/" + name.replace(".", "/")
        spec = ModuleSpec(name, loader, origin=base + ("/__init__.pyc" if entry[3] else ".pyc"), is_package=entry[3])
        spec.has_location = True
        if entry[3]:
            spec.submodule_search_locations = [base]
        return spec

    @staticmethod
    def create_module(spec):
        return None

    @staticmethod
    def exec_module(module):
        name = module.__spec__.name
        exec(code_of(name), module.__dict__)
        if name == "Cryptodome.Util._raw_api":
            link_cryptodome(module)
        elif name == "re._compiler":
            use_patterns(module)

    @staticmethod
    def get_code(name):
        return code_of(name)

    @staticmethod
    def get_source(name):
        return None

    @staticmethod
    def is_package(name):
        return modules[name][3]

    @staticmethod
    def get_filename(name):
        return Loader.find_spec(name).origin

    @staticmethod
    def get_data(path):
        with open(path, "rb") as file:
            return file.read()

    @staticmethod
    def get_resource_reader(name):
        from importlib.readers import FileReader
        reader = Loader.find_spec(name)
        reader.path = reader.origin
        return FileReader(reader)


def use_patterns(compiler):
    """Take regular expressions from the tables pack.py made with this same compiler, when they are there."""
    import _sre
    original = compiler.compile
    waiting = list(tables)

    def find(key):
        entry = patterns.get(key)
        # The tables unpack one by one, when yt-dlp gets to the step that needs them: starting,
        # finding the extractor for an address, looking for other sites' players in a page.
        while entry is None and waiting:
            if len(waiting) == 2 and "yt_dlp.extractor.lazy_extractors" not in sys.modules:
                break
            if len(waiting) == 1 and len(unpacked) < 8:
                break
            patterns.update(loads(_kitepack.unpack(*waiting.pop(0))))
            entry = patterns.get(key)
        return entry

    def compile(p, flags=0):
        if type(p) is str or type(p) is bytes:
            entry = find((p, flags))
            if entry is not None:
                final, code, groups, names, order = entry
                return _sre.compile(p, final, memoryview(code).cast("I").tolist(), groups, dict(names), order)
        return original(p, flags)

    compiler.compile = compile


def link_cryptodome(api):
    """PyCryptodome opens one small library per algorithm; here they are all in this program."""
    if api.backend == "cffi":
        def load(name, cdecl):
            library = api.ffi.dlopen(None)
            api.ffi.cdef(cdecl)
            return library
    else:
        def load(name, cdecl):
            return api.CDLL(None)
    api.load_pycryptodome_raw_lib = load


def run():
    import gc
    import os
    sys.frozen = True
    sys._MEIPASS = home
    # Right after the importers of built-in and frozen modules, before the one for files.
    sys.meta_path.insert(2, Loader)
    gc.disable()  # importing creates no garbage worth looking for
    status = 1
    try:
        import yt_dlp
        gc.freeze()
        gc.enable()
        yt_dlp.main()
        status = 0
    except SystemExit as exit:
        status = exit.code
        if status is None:
            status = 0
        elif not isinstance(status, int):
            print(status, file=sys.stderr)
            status = 1
    # What Python does at exit, without taking every module apart first: the process is gone anyway.
    import atexit
    if "threading" in sys.modules:
        sys.modules["threading"]._shutdown()
    atexit._run_exitfuncs()
    for stream in (sys.stdout, sys.stderr):
        try:
            stream.flush()
        except Exception:
            status = status or 120
    os._exit(status & 0xFF)
