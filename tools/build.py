#!/usr/bin/env python3
"""One-command build for the socket rack: CSV -> two-colour <stem>.3mf.

Regenerates `cylinders.scad` from the CSV, then renders the base and label
parts and packs them into a two-colour 3MF **beside the CSV, named after it**
(e.g. `craftsman_sae_impact.csv` -> `craftsman_sae_impact.3mf`).

Usage:
    python3 tools/build.py                                  # default CSV
    python3 tools/build.py other_sockets.csv
    python3 tools/build.py other_sockets.csv --rows 1        # force a single row
    python3 tools/build.py other_sockets.csv --stl          # + a single-colour STL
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

Notes:
    * `cylinders.scad` is always written in the project dir (rack.scad includes
      it by that fixed name). It is only rewritten when its contents change, so
      the mtimes that `--reuse` compares are not bumped needlessly.
    * The 3MF lands next to the CSV as <csv stem>.3mf. When the rack is longer
      than the printer bed (rack.scad `max_tile`, default 250 mm) it is split
      into dovetail-joined tiles and one 3MF is written per tile instead:
      <stem>_tile1of2.3mf, <stem>_tile2of2.3mf, ... Pass `--define max_tile=0`
    to force a single piece, or `--define max_tile=NN` to change the limit.
    The tile count is read from the model; each tile base render runs the
    chamfer, so a split build takes roughly one base render per tile.

Python 3 standard library only.
"""
import argparse
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

PROJECT_DIR = Path(__file__).resolve().parent.parent
TOOLS_DIR = PROJECT_DIR / "tools"
DEFAULT_CSV = "craftsman_sae_impact.csv"


def run(cmd, quiet=False, env=None):
    """Run a subprocess, streaming its output; abort on non-zero exit.

    In quiet mode the child's output is captured and only shown if it fails.
    """
    if not quiet:
        print("+", " ".join(str(c) for c in cmd), flush=True)
        proc = subprocess.run([str(c) for c in cmd], env=env)
    else:
        proc = subprocess.run([str(c) for c in cmd], env=env,
                              stdout=subprocess.PIPE,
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


def generate_data(csv, units, output, quiet=False, rows=None, no_spread=False):
    """Regenerate cylinders.scad, but only rewrite it if the content changed.

    Returns True if the file changed (so callers know a re-render is needed).
    """
    tmp = output.with_name(output.stem + ".tmp" + output.suffix)
    cmd = [sys.executable, TOOLS_DIR / "csv_to_scad.py", "--units", units,
           "-o", tmp]
    if rows is not None:
        # only affects the generator's label-fit warnings, but they must be
        # computed for the layout actually being built
        cmd += ["--rows", str(rows)]
    if no_spread:
        cmd.append("--no-spread")
    cmd.append(csv)
    run(cmd, quiet=quiet)
    new = tmp.read_bytes()
    if output.is_file() and output.read_bytes() == new:
        tmp.unlink()
        if not quiet:
            print(f"{output.name} unchanged")
        return False
    tmp.replace(output)
    return True


def check_data_unchanged(cylinders, expected, quiet=False):
    """Warn if cylinders.scad was rewritten by another build while we rendered.

    cylinders.scad is a single fixed-name file shared by every build, so two
    builds of different CSVs running at once silently feed each other's data to
    rack.scad -- the second render picks up the first one's sockets. The symptom
    is baffling (a tile index that suddenly does not exist, or the wrong rack).
    Catch it here rather than leave it to be diagnosed from the geometry.
    """
    if not cylinders.is_file() or cylinders.read_bytes() == expected:
        return True
    print(f"error: {cylinders.name} changed while this build was rendering.",
          file=sys.stderr)
    print("       Another build of a different CSV is running concurrently and "
          "overwrote the shared\n       data file. The output above may be built "
          "from the wrong sockets. Re-run this build alone.",
          file=sys.stderr)
    return False


def query_tiles(openscad, rack, units, defines, quiet=False):
    """Ask rack.scad how many printable tiles it needs (0 => single piece).

    Runs the cheap `part="info"` branch (a 1 mm cube, no chamfer/CGAL work) and
    reads the `split: N tile(s)` echo. Any failure falls back to 1.
    """
    model_dir = rack.parent
    env = dict(os.environ)
    env["OPENSCADPATH"] = str(model_dir) + (
        os.pathsep + env["OPENSCADPATH"] if env.get("OPENSCADPATH") else "")
    with tempfile.NamedTemporaryFile(suffix=".stl", delete=False) as tf:
        tmp = tf.name
    try:
        cmd = [str(openscad), "-o", tmp, "-D", 'part="info"',
               "-D", f'units="{units}"']
        for d in defines:
            cmd += ["-D", d]
        cmd.append(str(rack))
        proc = subprocess.run(cmd, cwd=str(model_dir), env=env,
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                              text=True)
        m = re.search(r"split:\s*(\d+)\s*tile", proc.stdout)
        if m:
            return int(m.group(1))
        if not quiet:
            print("warning: could not read tile count; assuming 1", file=sys.stderr)
        return 1
    finally:
        try:
            os.unlink(tmp)
        except OSError:
            pass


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
        description="Build the two-colour socket-rack 3MF (and optionally an STL) "
                    "from a CSV.",
        formatter_class=argparse.RawDescriptionHelpFormatter, epilog=__doc__)
    p.add_argument("csv", nargs="?", default=DEFAULT_CSV,
                   help=f"CSV to build (default: {DEFAULT_CSV})")
    p.add_argument("--units", choices=["mm", "inch"], default="inch",
                   help="units of the CSV diameters (default: inch)")
    p.add_argument("--rows", type=int, choices=[1, 2], default=None,
                   help="force 1 or 2 rows (default: the model's own choice, "
                        "which is 2 whenever the data allows it)")
    p.add_argument("--no-spread", action="store_true",
                   help="pack each row at its own pitch instead of spreading it "
                        "across the full rack length (rack.scad spread_rows=false)")
    p.add_argument("--base-color", default=None, metavar="HEX",
                   help="base colour (default: #9AA0A6)")
    p.add_argument("--label-color", default=None, metavar="HEX",
                   help="label colour (default: #FF6F00)")
    p.add_argument("--stl", action="store_true",
                   help="also write <stem>.stl (single colour, base+labels "
                        "fused) for viewers/slicers with no 3MF support")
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
    # Every render (tile query, 3MF parts, STL) shares one -D list, so --rows
    # cannot be applied to one path and forgotten on another.
    defines = list(args.define)
    if args.rows is not None:
        defines.append(f"rows={args.rows}")
    if args.no_spread:
        defines.append("spread_rows=false")
    cylinders = PROJECT_DIR / "cylinders.scad"
    rack = PROJECT_DIR / "rack.scad"
    if not rack.is_file():
        sys.exit(f"error: model not found: {rack}")

    if not args.quiet:
        print(f"building {out.name} from {csv.name} (units={args.units})")
        if args.reuse and not args.keep:
            print("  (--reuse implies --keep so the base STL can be reused)")

    # 1. data: CSV -> cylinders.scad (unchanged content keeps its mtime)
    generate_data(csv, args.units, cylinders, quiet=args.quiet, rows=args.rows,
                    no_spread=args.no_spread)
    data_snapshot = cylinders.read_bytes() if cylinders.is_file() else None

    # 2. how many printable tiles does this rack need?
    openscad = args.openscad or shutil.which("openscad")
    if not openscad:
        sys.exit("error: openscad not found on PATH; pass --openscad")
    n_tiles = query_tiles(openscad, rack, args.units, defines, quiet=args.quiet)

    def make_cmd(out_path, tile):
        c = [sys.executable, TOOLS_DIR / "make_colored_3mf.py",
             "--input", rack, "--output", out_path,
             "--define", f'units="{args.units}"']
        for opt in ("base_color", "label_color", "openscad"):
            val = getattr(args, opt)
            if val is not None:
                c += ["--" + opt.replace("_", "-"), val]
        if args.reuse:
            c.append("--reuse")
        if args.keep or args.reuse:
            # --reuse can only skip the base render if the base STL was kept, so
            # pair them (announced below).
            c.append("--keep")
        for d in defines:
            c += ["--define", d]
        if tile is not None:
            c += ["--define", f"tile={tile}"]
        return c

    # 3. colour 3MF(s): base + labels -> <stem>.3mf (one file per tile)
    outputs = []
    stl_outputs = []
    if n_tiles <= 1:
        outputs.append(out)
        run(make_cmd(out, None), quiet=args.quiet)
    else:
        if not args.quiet:
            print(f"rack needs {n_tiles} tiles; writing one 3MF per tile "
                  f"(each base render repeats the chamfer's Minkowski sums, so "
                  f"this is roughly {n_tiles}x a single build)")
        for g in range(1, n_tiles + 1):
            out_g = out.with_name(f"{out.stem}_tile{g}of{n_tiles}.3mf")
            outputs.append(out_g)
            run(make_cmd(out_g, g), quiet=args.quiet)

    # 4. optional single-colour STL (base + raised labels fused)
    #    Some viewers -- f3d 2.2.x among them -- cannot read 3MF at all, and the
    #    intermediate _base/_labels STLs are deleted unless --keep is passed.
    if args.stl:
        stl_env = dict(os.environ)
        stl_env["OPENSCADPATH"] = str(rack.parent) + (
            os.pathsep + stl_env["OPENSCADPATH"]
            if stl_env.get("OPENSCADPATH") else "")
        for g in range(1, n_tiles + 1):
            tile = None if n_tiles <= 1 else g
            stl = out.with_name(out.stem +
                               ("" if n_tiles <= 1 else f"_tile{g}of{n_tiles}")
                               + ".stl")
            c = [openscad, "-o", stl, "-D", 'part="all"',
                 "-D", f'units="{args.units}"']
            if tile is not None:
                c += ["-D", f"tile={tile}"]
            for d in defines:
                c += ["-D", d]
            # the model must be last, and include <cylinders.scad> needs
            # OPENSCADPATH to resolve (same env as the other renders)
            c.append(str(rack))
            if not args.quiet:
                print(f"writing {stl.name} (single colour)")
            run(c, quiet=args.quiet, env=stl_env)
            stl_outputs.append(stl)

    # 5. best-effort validation against the slicers' reader
    ok = check_data_unchanged(cylinders, data_snapshot, quiet=args.quiet)
    for path in outputs:
        if not validate(path, quiet=args.quiet):
            print(f"error: {path} failed lib3mf validation", file=sys.stderr)
            ok = False
    if not ok:
        sys.exit(1)

    built = [out.name] if n_tiles <= 1 else \
        [f"{n_tiles} tiles: " + ", ".join(p.name for p in outputs)]
    if stl_outputs:
        built.append("STL: " + ", ".join(p.name for p in stl_outputs))
    print("built " + "; ".join(built))
    return 0


if __name__ == "__main__":
    sys.exit(main())
