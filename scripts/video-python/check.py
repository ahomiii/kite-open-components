"""Checks of the finished yt-dlp, run inside it as a plugin (build.sh): the C code linked into the
program and the modules' data files work. Prints `kite-check ok` or ends the program with an error."""
import sys


def check():
    import re
    import ssl
    import zlib

    from yt_dlp.aes import aes_cbc_decrypt_bytes, aes_gcm_decrypt_and_verify_bytes
    from yt_dlp.dependencies import Cryptodome, brotli, certifi, curl_cffi, requests, urllib3, websockets
    from yt_dlp.networking.common import _REQUEST_HANDLERS

    assert all((Cryptodome, brotli, certifi, curl_cffi, requests, urllib3, websockets))
    assert {"Urllib", "Requests", "CurlCFFI", "Websockets"} <= set(_REQUEST_HANDLERS)

    # PyCryptodome: FIPS 197 / SP 800-38A / RFC 4493 vectors, and a round trip for the rest.
    key = bytes.fromhex("2b7e151628aed2a6abf7158809cf4f3c")
    block = bytes.fromhex("6bc1bee22e409f96e93d7e117393172a")
    assert aes_cbc_decrypt_bytes(bytes.fromhex("7649abac8119b246cee98e9b12e9197d"), key, bytes(range(16))) == block
    AES = Cryptodome.AES
    assert AES.new(key, AES.MODE_ECB).encrypt(block).hex() == "3ad77bb40d7a3660a89ecaf32466ef97"
    sealed = AES.new(key, AES.MODE_GCM, b"n" * 12).encrypt_and_digest(b"kite" * 9)
    assert aes_gcm_decrypt_and_verify_bytes(sealed[0], key, sealed[1], b"n" * 12) == b"kite" * 9
    assert AES.new(key, AES.MODE_CTR, nonce=b"n" * 8).encrypt(block) != block
    assert Cryptodome.CMAC.new(key, block, AES).hexdigest() == "070a16b46b4d4144f79bdd9dd04a287c"
    assert Cryptodome.SHA1.new(b"abc").hexdigest() == "a9993e364706816aba3e25717850c26c9cd0d89d"
    fish = Cryptodome.Blowfish.new(b"\0" * 8, Cryptodome.Blowfish.MODE_ECB)
    assert fish.encrypt(b"\0" * 8).hex() == "4ef997456198dd78"
    private = Cryptodome.RSA.generate(1024)
    public = Cryptodome.RSA.import_key(private.public_key().export_key())
    for padding in (Cryptodome.PKCS1_OAEP, Cryptodome.PKCS1_v1_5):
        box = padding.new(public).encrypt(b"kite")
        opened = padding.new(private)
        assert (opened.decrypt(box) if padding is Cryptodome.PKCS1_OAEP else opened.decrypt(box, None)) == b"kite"

    # Response encodings and page character sets.
    from compression import zstd
    assert zstd.decompress(zstd.compress(b"kite" * 99)) == b"kite" * 99
    assert brotli.decompress(bytes.fromhex("8f01806b69746503")) == b"kite"
    assert zlib.decompress(zlib.compress(b"kite")) == b"kite"
    for name in ("shift_jis", "euc_jp", "iso2022_jp", "euc_kr", "gb18030", "big5", "big5hkscs", "cp949", "windows-1251", "utf-16", "idna"):
        "abc".encode(name).decode(name)
    assert "日本語".encode("shift_jis").hex() == "93fa967b8cea"

    # Certificates (the file beside the program), and a context like yt-dlp's.
    context = ssl.create_default_context(cafile=certifi.where())
    assert len(context.get_ca_certs()) > 100
    from curl_cffi import Curl
    Curl().close()

    # Patterns taken from the tables are what Python's own compiler makes.
    import re._compiler as compiler
    from yt_dlp.extractor.lazy_extractors import YoutubeIE
    assert compiler.compile.__module__ == "_kite_boot" and YoutubeIE._match_valid_url("https://youtu.be/BaW_jenozKc")
    assert re.compile(YoutubeIE._VALID_URL).groupindex["id"]
    print("kite-check ok")


try:
    check()
except BaseException:
    import os
    import traceback
    traceback.print_exc()
    sys.stderr.flush()
    os._exit(70)
