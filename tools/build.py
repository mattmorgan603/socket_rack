#!/usr/bin/env python3
"""One-command build for the socket rack: CSV -> two-colour <stem>.3mf.

Regenerates `cylinders.scad` from the CSV, then renders the base and label
parts and packs them into a two-colour 3MF **beside the CSV, named after it**
(e.g. `craftsman_sae_impact.csv` -> `craftsman_sae_impact.3mf`).

Usage:
    python3 tools/build.py                                  # default CSV
    python3 tools/build.py other_sockets.csv
    python3 tools/build.py other_sockets.csv --units mm
    python3 tools/build.py --reuse --keep                   # dev loop

Options:
    csv                 CSV to build (default: craftsman_sae_impact.csv).
    --units mm|inch     Units of the CSV diameters; must match the data. Default
                        inch (this project). Forced on both the generator and
                        rack.scad via -D, so data and model can't disagree.
    --base-color HEX    Base colour (default #9AA0A6).
    --label-color HEX   Label colour (default #FF6F00).
    --reuse             Skip the base render when its kept STL is newer than
                        the sources (implies --keep; only useful if
                        cylinders.scad did not change).
    --keep              Keep the intermediate base/labels STLs.
    --openscad PATH     OpenSCAD executable (default: found on PATH).
    --define KEY=VALUE  Extra -D passed to every render (repeatable).
    -q, --quiet         Only print the final result.

Notes:
    * `cylinders.scad` is always written in the project dir (rack.scad includes
      it by that fixed name). It is only rewritten when its contents change, so
      the mtimes that `--reuse` compares are not bumped needlessly.
    * The 3MF lands next to the CSV as <csv stem>.3mf.

Python 3 standard library only.
"""
import argparse
import subprocess
import sys
from pathlib import Path

PROJECT_DIR = Path(__file__).resolve().parent.parent
TOOLS_DIR = PROJECT_DIR / "tools"
DEFAULT_CSV = "craftsman_sae_impact.csv"


def run(cmd, quiet=False):
    """Run a subprocess, streaming its output; abort on non-zero exit.

    In quiet mode the child's output is captured and only shown if it fails.
    """
    if not quiet:
        print("+", " ".join(str(c) for c in cmd), flush=True)
        proc = subprocess.run([str(c) for c in cmd])
    else:
        proc = subprocess.run([str(c) for c in cmd], stdout=subprocess.PIPE,
                              stderr=subprocess.STDOUT, text=True)
    if proc.returncode != 0:
        if quiet and proc.stdout:
            print(proc.stdout, file=sys.stderr)
        sys.exit(proc.returncode)


def resolve_csv(arg):
    """Resolve the CSV argument against cwd, then the project dir."""
    p = Path(arg)
    if p.is_file():
        return p.resolve()
    cand = PROJECT_DIR / arg
    if cand.is_file():
        return cand.resolve()
    sys.exit(f"error: CSV not found: {arg}")


def generate_data(csv, units, output, quiet=False):
    """Regenerate cylinders.scad, but only rewrite it if the content changed.

    Returns True if the file changed (so callers know a re-render is needed).
    """
    tmp = output.with_name(output.stem + ".tmp" + output.suffix)
    run([sys.executable, TOOLS_DIR / "csv_to_scad.py", "--units", units,
         "-o", tmp, csv], quiet=quiet)
    new = tmp.read_bytes()
    if output.is_file() and output.read_bytes() == new:
        tmp.unlink()
        if not quiet:
            print(f"{output.name} unchanged")
        return False
    tmp.replace(output)
    return True


def validate(path, quiet=False):
    """Validate with the slicers' reader if lib3mf is available (best effort)."""
    proc = subprocess.run([sys.executable, TOOLS_DIR / "validate_3mf.py",
                           str(path)], stdout=subprocess.PIPE,
                          stderr=subprocess.STDOUT, text=True)
    if proc.returncode == 2:            # lib3mf not installed: skip quietly
        return True
    if not quiet:
        print(proc.stdout.strip())
    return proc.returncode == 0


def main(argv=None):
    p = argparse.ArgumentParser(
        description="Build the two-colour socket-rack 3MF from a CSV.",
        formatter_class=argparse.RawDescriptionHelpFormatter, epilog=__doc__)
    p.add_argument("csv", nargs="?", default=DEFAULT_CSV,
                   help=f"CSV to build (default: {DEFAULT_CSV})")
    p.add_argument("--units", choices=["mm", "inch"], default="inch",
                   help="units of the CSV diameters (default: inch)")
    p.add_argument("--base-color", default=None, metavar="HEX",
                   help="base colour (default: #9AA0A6)")
    p.add_argument("--label-color", default=None, metavar="HEX",
                   help="label colour (default: #FF6F00)")
    p.add_argument("--reuse", action="store_true",
                   help="skip an up-to-date base render (implies --keep)")
    p.add_argument("--keep", action="store_true",
                   help="keep the intermediate base/labels STLs")
    p.add_argument("--openscad", default=None, metavar="PATH",
                   help="OpenSCAD executable (default: found on PATH)")
    p.add_argument("--define", action="append", default=[], metavar="KEY=VALUE",
                   help="extra -D passed to every render (repeatable)")
    p.add_argument("-q", "--quiet", action="store_true",
                   help="only print the final result")
    args = p.parse_args(argv)

    csv = resolve_csv(args.csv)
    out = csv.with_suffix(".3mf")                 # beside the CSV, named after it
    cylinders = PROJECT_DIR / "cylinders.scad"
    rack = PROJECT_DIR / "rack.scad"
    if not rack.is_file():
        sys.exit(f"error: model not found: {rack}")

    if not args.quiet:
        print(f"building {out.name} from {csv.name} (units={args.units})")
        if args.reuse and not args.keep:
            print("  (--reuse implies --keep so the base STL can be reused)")

    # 1. data: CSV -> cylinders.scad (unchanged content keeps its mtime)
    generate_data(csv, args.units, cylinders, quiet=args.quiet)

    # 2. colour 3MF: base + label inlay -> <stem>.3mf
    cmd = [sys.executable, TOOLS_DIR / "make_colored_3mf.py",
           "--input", rack, "--output", out,
           "--define", f'units="{args.units}"']
    for opt in ("base_color", "label_color", "openscad"):
        val = getattr(args, opt)
        if val is not None:
            cmd += ["--" + opt.replace("_", "-"), val]
    if args.reuse:
        cmd.append("--reuse")
    if args.keep or args.reuse:
        # --reuse can only skip the base render if the base STL was kept, so
        # pair them (announced below).
        cmd.append("--keep")
    for d in args.define:
        cmd += ["--define", d]
    run(cmd, quiet=args.quiet)

    # 3. best-effort validation against the slicers' reader
    ok = validate(out, quiet=args.quiet)
    if not ok:
        sys.exit(f"error: {out} failed lib3mf validation")

    print(f"built {out.name}" + ("" if ok else " (unvalidated)"))
    return 0


if __name__ == "__main__":
    sys.exit(main())
