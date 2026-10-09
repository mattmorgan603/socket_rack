#!/usr/bin/env python3
"""Validate a 3MF with the same reader the slicers use (lib3mf).

Bambu Studio, OrcaSlicer and PrusaSlicer all read 3MF through lib3mf. On this
machine that library ships with the OS (`lib3MF.so.1.8.1.0`), so we can drive
it directly with ctypes and see the exact read result and any warnings without
opening a slicer. That catches the class of breakage that a "it loads in my
tool" check misses -- e.g. triangle properties without an object-level default
property, which lib3mf reports as a warning.

Usage:
    python3 tools/validate_3mf.py craftsman_sae_impact.3mf
    python3 tools/validate_3mf.py a.3mf b.3mf

Exit status is non-zero if any file fails to read or produces warnings.
Requires the system lib3mf shared library; if it is not found the script says
so and exits with status 2 (nothing to validate against).

Python 3 standard library only (ctypes).
"""
import ctypes
import ctypes.util
import os
import sys

# lib3mf reader warning levels (NMR_ModelReaderWarnings.h).
_WARN_LEVELS = {
    0: "FATAL",
    1: "INVALID_MANDATORY",
    2: "MISSING_MANDATORY",
    3: "INVALID_OPTIONAL",
}


def _find_library():
    name = ctypes.util.find_library("3MF") or ctypes.util.find_library("3mf")
    if name:
        return name
    for path in (
        "/usr/lib/x86_64-linux-gnu/lib3MF.so.1",
        "/usr/lib/x86_64-linux-gnu/lib3MF.so",
        "/usr/lib/lib3MF.so.1",
        "/usr/local/lib/lib3MF.so",
    ):
        if os.path.exists(path):
            return path
    return None


def _bind(lib):
    VP, U, R = ctypes.c_void_p, ctypes.c_uint32, ctypes.c_int
    sigs = {
        "lib3mf_createmodel": ([ctypes.POINTER(VP)], R),
        "lib3mf_model_queryreader": ([VP, ctypes.c_char_p, ctypes.POINTER(VP)], R),
        "lib3mf_reader_readfromfileutf8": ([VP, ctypes.c_char_p], R),
        "lib3mf_reader_getwarningcount": ([VP, ctypes.POINTER(U)], R),
        "lib3mf_reader_getwarningutf8": (
            [VP, U, ctypes.POINTER(U), ctypes.c_char_p, U, ctypes.POINTER(U)], R),
    }
    for fn, (args, ret) in sigs.items():
        f = getattr(lib, fn)
        f.argtypes = args
        f.restype = ret


def validate(lib, path):
    """Return (read_result, [warning strings]) for one 3MF."""
    ctypes_ = ctypes
    VP = ctypes_.c_void_p
    U = ctypes_.c_uint32
    model = VP()
    lib.lib3mf_createmodel(ctypes.byref(model))
    reader = VP()
    lib.lib3mf_model_queryreader(model, b"3mf", ctypes.byref(reader))
    rc = lib.lib3mf_reader_readfromfileutf8(reader, path.encode())
    count = U(0)
    lib.lib3mf_reader_getwarningcount(reader, ctypes.byref(count))
    warnings = []
    for i in range(count.value):
        code = U(0)
        need = U(0)
        lib.lib3mf_reader_getwarningutf8(
            reader, i, ctypes.byref(code), None, 0, ctypes.byref(need))
        buf = ctypes.create_string_buffer(need.value + 2)
        lib.lib3mf_reader_getwarningutf8(
            reader, i, ctypes.byref(code), buf, need.value + 1, ctypes.byref(need))
        level = _WARN_LEVELS.get(code.value, str(code.value))
        warnings.append(f"{level}: {buf.value.decode('utf-8', 'replace')}")
    return rc, warnings


def main(argv):
    paths = argv[1:]
    if not paths:
        print(__doc__.strip())
        return 2
    libname = _find_library()
    if not libname:
        print("lib3mf not found; cannot validate (install lib3mf or skip).",
              file=sys.stderr)
        return 2
    lib = ctypes.CDLL(libname)
    _bind(lib)
    failed = False
    for path in paths:
        if not os.path.exists(path):
            print(f"{path}: MISSING")
            failed = True
            continue
        rc, warnings = validate(lib, path)
        if rc != 0 or warnings:
            failed = True
        status = "OK" if (rc == 0 and not warnings) else "PROBLEM"
        print(f"{path}: {status} (read={rc}, warnings={len(warnings)})")
        for w in warnings:
            print(f"    {w}")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
