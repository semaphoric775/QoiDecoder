"""QOI reference encoder and decoder using the phoboslab qoi.h C implementation."""

import os
import struct
import subprocess

_TESTS_DIR = os.path.dirname(os.path.abspath(__file__))
_ENC_SRC   = os.path.join(_TESTS_DIR, "qoi_enc_ref.c")
_DEC_SRC   = os.path.join(_TESTS_DIR, "qoi_dec_ref.c")
_QOI_H     = os.path.join(_TESTS_DIR, "qoi.h")
_ENC_BIN   = os.path.join(_TESTS_DIR, "sim_build", "qoi_enc_ref")
_DEC_BIN   = os.path.join(_TESTS_DIR, "sim_build", "qoi_dec_ref")


def _build(src, out):
    os.makedirs(os.path.dirname(out), exist_ok=True)
    subprocess.run(
        ["cc", "-O2", "-I", _TESTS_DIR, src, "-o", out],
        check=True,
    )


def _ensure_enc():
    src_mtime = os.path.getmtime(_ENC_SRC)
    if not os.path.exists(_ENC_BIN) or os.path.getmtime(_ENC_BIN) < src_mtime:
        _build(_ENC_SRC, _ENC_BIN)


def _ensure_dec():
    src_mtime = os.path.getmtime(_DEC_SRC)
    if not os.path.exists(_DEC_BIN) or os.path.getmtime(_DEC_BIN) < src_mtime:
        _build(_DEC_SRC, _DEC_BIN)


def encode(pixels, width, height, channels=4, colorspace=0):
    """
    pixels: list of (r,g,b,a) tuples, row-major, length == width*height
    Returns: bytearray of QOI-encoded bytes (header + chunks + end-marker).
    """
    _ensure_enc()

    raw = bytearray()
    for px in pixels:
        r, g, b, a = px if len(px) == 4 else (*px, 255)
        if channels == 4:
            raw += struct.pack("BBBB", r, g, b, a)
        else:
            raw += struct.pack("BBB", r, g, b)

    result = subprocess.run(
        [_ENC_BIN, str(width), str(height), str(channels), str(colorspace)],
        input=bytes(raw),
        capture_output=True,
    )
    if result.returncode != 0:
        raise RuntimeError(f"qoi_enc_ref failed: {result.stderr.decode()}")
    return bytearray(result.stdout)


def decode(qoi_bytes, channels=4):
    """
    qoi_bytes: bytearray of QOI-encoded data (as produced by encode())
    Returns: list of (r,g,b,a) tuples
    """
    _ensure_dec()

    result = subprocess.run(
        [_DEC_BIN, str(channels)],
        input=bytes(qoi_bytes),
        capture_output=True,
    )
    if result.returncode != 0:
        raise RuntimeError(f"qoi_dec_ref failed: {result.stderr.decode()}")

    raw = result.stdout
    stride = channels
    pixels = []
    for i in range(0, len(raw), stride):
        if channels == 4:
            pixels.append(tuple(raw[i:i+4]))
        else:
            r, g, b = raw[i], raw[i+1], raw[i+2]
            pixels.append((r, g, b, 255))
    return pixels


def pack_to_beats(qoi_bytes):
    """Pack a bytearray into a list of (tdata, tkeep) 5-byte beat tuples."""
    beats = []
    i = 0
    while i < len(qoi_bytes):
        chunk = qoi_bytes[i:i+5]
        nbytes = len(chunk)
        tdata = 0
        for j, b in enumerate(chunk):
            tdata |= b << (32 - 8 * j)
        tkeep = ((1 << nbytes) - 1) << (5 - nbytes)
        beats.append((tdata, tkeep))
        i += 5
    return beats
