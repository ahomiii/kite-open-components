// The launcher of Kite's yt-dlp (VideoTools/yt-dlp): CPython, OpenSSL, zstd, brotli, cffi's backend
// and PyCryptodome's C code linked into one program, with every Python module it needs compressed in
// its __PYMODS,__pack section (written by pack.py, imported by boot.py).
#define PY_SSIZE_T_CLEAN
#include <Python.h>
#include <mach-o/dyld.h>
#include <mach-o/getsect.h>
#include <mach-o/ldsyms.h>
#include <stdint.h>
#include <string.h>
#include <sys/param.h>
#define ZSTD_STATIC_LINKING_ONLY
#include <zstd.h>

// yt-dlp only unpacks brotli responses. These stand in for the encoder (0.6 MB), which the brotli
// module also refers to: creating a compressor fails like running out of memory.
#include <brotli/encode.h>
BrotliEncoderState *BrotliEncoderCreateInstance(brotli_alloc_func a, brotli_free_func f, void *o) { return NULL; }
void BrotliEncoderDestroyInstance(BrotliEncoderState *s) {}
BROTLI_BOOL BrotliEncoderSetParameter(BrotliEncoderState *s, BrotliEncoderParameter p, uint32_t v) { return BROTLI_FALSE; }
BROTLI_BOOL BrotliEncoderCompressStream(BrotliEncoderState *s, BrotliEncoderOperation op, size_t *in, const uint8_t **next_in,
                                        size_t *out, uint8_t **next_out, size_t *total) { return BROTLI_FALSE; }
BROTLI_BOOL BrotliEncoderIsFinished(BrotliEncoderState *s) { return BROTLI_FALSE; }
BROTLI_BOOL BrotliEncoderHasMoreOutput(BrotliEncoderState *s) { return BROTLI_FALSE; }
const uint8_t *BrotliEncoderTakeOutput(BrotliEncoderState *s, size_t *size) { *size = 0; return NULL; }

PyMODINIT_FUNC PyInit__brotli(void);
PyMODINIT_FUNC PyInit__cffi_backend(void);

// Section layout (little endian): "KITEPYM1", count of raw modules, then for each a name (48 bytes),
// is-package flag, offset and length; after those the offset and length of the index (marshal data).
struct raw_module { char name[48]; uint32_t package, offset, length; };
struct header { char magic[8]; uint32_t raws, index_offset, index_length, reserved; struct raw_module raw[]; };

static const uint8_t *pack;
static unsigned long pack_size;

static PyObject *pack_index(PyObject *self, PyObject *unused) {
    const struct header *h = (const void *)pack;
    return PyMemoryView_FromMemory((char *)pack + h->index_offset, h->index_length, PyBUF_READ);
}

// unpack(offset, compressed length, length): one zstd frame of the section, as bytes.
static PyObject *pack_unpack(PyObject *self, PyObject *args) {
    Py_ssize_t offset, length, size;
    if (!PyArg_ParseTuple(args, "nnn", &offset, &length, &size)) return NULL;
    if (offset < 0 || length < 0 || size < 0 || (unsigned long)offset > pack_size || (unsigned long)length > pack_size - (unsigned long)offset)
        return PyErr_Format(PyExc_ValueError, "bad module range");
    PyObject *out = PyBytes_FromStringAndSize(NULL, size);
    if (!out) return NULL;
    size_t got = ZSTD_decompress(PyBytes_AS_STRING(out), size, pack + offset, length);
    if (ZSTD_isError(got) || got != (size_t)size) {
        Py_DECREF(out);
        return PyErr_Format(PyExc_ImportError, "the bundled Python modules are damaged");
    }
    return out;
}

static PyMethodDef pack_methods[] = {
    {"index", pack_index, METH_NOARGS, NULL}, {"unpack", pack_unpack, METH_VARARGS, NULL}, {NULL}};
static struct PyModuleDef pack_module = {PyModuleDef_HEAD_INIT, "_kitepack", NULL, 0, pack_methods};
static PyObject *init_pack(void) { return PyModule_Create(&pack_module); }

int main(int argc, char **argv) {
    pack = getsectiondata(&_mh_execute_header, "__PYMODS", "__pack", &pack_size);
    const struct header *h = (const void *)pack;
    if (!pack || pack_size < sizeof *h || memcmp(h->magic, "KITEPYM1", 8) || h->raws > 64) {
        fputs("yt-dlp: no Python modules\n", stderr);
        return 1;
    }
    static struct _frozen frozen[65];
    for (uint32_t i = 0; i < h->raws; i++)
        frozen[i] = (struct _frozen){h->raw[i].name, pack + h->raw[i].offset, (int)h->raw[i].length, (int)h->raw[i].package};
    PyImport_FrozenModules = frozen;
    PyImport_AppendInittab("_kitepack", init_pack);
    PyImport_AppendInittab("_brotli", PyInit__brotli);
    PyImport_AppendInittab("_cffi_backend", PyInit__cffi_backend);

    char raw[MAXPATHLEN], path[MAXPATHLEN];
    uint32_t length = sizeof raw;
    if (_NSGetExecutablePath(raw, &length) || !realpath(raw, path)) return 1;
    char *slash = strrchr(path, '/');
    char home[MAXPATHLEN + 16];
    snprintf(home, sizeof home, "%.*s/_internal", (int)(slash - path), path);

    // Nothing from the environment or the user's site folder, and text is UTF-8: what the official
    // program's launcher ends up with.
    PyPreConfig pre;
    PyPreConfig_InitIsolatedConfig(&pre);
    pre.utf8_mode = 1;
    PyStatus status = Py_PreInitialize(&pre);
    if (PyStatus_Exception(status)) Py_ExitStatusException(status);
    PyConfig config;
    PyConfig_InitIsolatedConfig(&config);
    config.site_import = 0;
    config.write_bytecode = 0;
    config.install_signal_handlers = 1;
    config.pathconfig_warnings = 0;
    config.parse_argv = 0;
    config.module_search_paths_set = 1;
    wchar_t *whome = Py_DecodeLocale(home, NULL), *wpath = Py_DecodeLocale(path, NULL);
    status = PyWideStringList_Append(&config.module_search_paths, whome);
    if (!PyStatus_Exception(status)) status = PyConfig_SetString(&config, &config.home, whome);
    if (!PyStatus_Exception(status)) status = PyConfig_SetString(&config, &config.prefix, whome);
    if (!PyStatus_Exception(status)) status = PyConfig_SetString(&config, &config.exec_prefix, whome);
    if (!PyStatus_Exception(status)) status = PyConfig_SetString(&config, &config.executable, wpath);
    if (!PyStatus_Exception(status)) status = PyConfig_SetBytesArgv(&config, argc, argv);
    if (!PyStatus_Exception(status)) status = Py_InitializeFromConfig(&config);
    if (PyStatus_Exception(status)) Py_ExitStatusException(status);
    PyConfig_Clear(&config);

    PyObject *boot = PyImport_ImportModule("_kite_boot");
    PyObject *done = boot ? PyObject_CallMethod(boot, "run", NULL) : NULL;
    if (!done) PyErr_Print();  // also ends the process for SystemExit, with its status
    Py_XDECREF(done);
    Py_XDECREF(boot);
    return Py_FinalizeEx() < 0 ? 120 : done ? 0 : 1;
}
