#!/usr/bin/env python3
"""Merge the base and label parts of rack.scad into one two-colour 3MF.

The model exposes a `part` selector ("all" | "base" | "labels"); this tool
renders `part="base"` and `part="labels"` to STL with OpenSCAD, then packs the
two meshes into a single 3MF.

Colours are emitted the way the slicers actually read third-party files: the
3MF **Materials and Properties extension** (`xmlns:m` + `requiredextensions="m"`)
carries an `<m:colorgroup>`, and every triangle references a colour through
`pid`/`p1`/`p2`/`p3`. Bambu Studio builds its "Standard 3MF Import colour"
dialog from the per-triangle `pid` references (an object-level `pindex` over
core `<basematerials>` is ignored there), and this is also the plain
spec-standard colour channel for other readers. Still no third-party
dependencies or native libs.

Usage:
    python3 tools/make_colored_3mf.py
    python3 tools/make_colored_3mf.py --keep
    python3 tools/make_colored_3mf.py --reuse --keep
    python3 tools/make_colored_3mf.py --base-color '#9AA0A6' --label-color '#FF6F00'

Notes:
    * The base part still contains the chamfer's two Minkowski sums and takes
      roughly 2 minutes to render (CGAL). The labels part takes ~1 minute.
    * Intermediate STLs are named `<output stem>_base.stl` / `_labels.stl` next
      to the output and are deleted unless --keep is given. --reuse reuses an
      existing base STL when it is newer than rack.scad and cylinders.scad.

Python 3 standard library only; no third-party dependencies.
"""
import argparse
import os
import re
import struct
import subprocess
import sys
import zipfile
from pathlib import Path

CORE_NS = "http://schemas.microsoft.com/3dmanufacturing/core/2015/02"
MATERIAL_NS = "http://schemas.microsoft.com/3dmanufacturing/material/2015/02"
PKG_REL_NS = "http://schemas.openxmlformats.org/package/2006/relationships"
CT_NS = "http://schemas.openxmlformats.org/package/2006/content-types"
MODEL_REL_TYPE = "http://schemas.microsoft.com/3dmanufacturing/2013/01/3dmodel"

# Well clear of the object ids (2, 3) so a reader can't confuse the property
# group with an object. Any positive id works; 1000 matches common writers.
COLOR_GROUP_ID = 1000

DEFAULT_BASE_COLOR = "#9AA0A6"
DEFAULT_LABEL_COLOR = "#FF6F00"
WELD_DECIMALS = 6  # 1e-6 mm = 1 nm; exact duplicates weld, nothing real merges


def fail(msg, code=1):
    print(f"error: {msg}", file=sys.stderr)
    sys.exit(code)


def find_on_path(name):
    """Minimal `which`: return the first executable `name` on $PATH."""
    for d in os.environ.get("PATH", "").split(os.pathsep):
        cand = os.path.join(d, name)
        if os.path.isfile(cand) and os.access(cand, os.X_OK):
            return cand
    return None


def norm_color(value, what):
    m = re.fullmatch(r"#?([0-9a-fA-F]{6})", value.strip())
    if not m:
        fail(f"{what} must be a 6-digit hex colour like #FF6F00, got {value!r}")
    return "#" + m.group(1).upper()


# --- STL reading ------------------------------------------------------------
def parse_stl(path):
    """Return a list of triangles, each ((x,y,z), (x,y,z), (x,y,z))."""
    data = path.read_bytes()
    if len(data) >= 84:
        (n,) = struct.unpack_from("<I", data, 80)
        if 84 + 50 * n == len(data):
            return parse_binary_stl(data, n)
    return parse_ascii_stl(data)


def parse_binary_stl(data, n):
    tris = []
    body = data[84:84 + 50 * n]
    for rec in struct.iter_unpack("<12fH", body):
        # rec = nx,ny,nz, v0x,v0y,v0z, v1x,v1y,v1z, v2x,v2y,v2z, attr
        tris.append((rec[3:6], rec[6:9], rec[9:12]))
    return tris


def parse_ascii_stl(data):
    text = data.decode("utf-8", "ignore")
    verts = []
    for line in text.splitlines():
        s = line.strip()
        if s.startswith("vertex"):
            parts = s.split()
            if len(parts) >= 4:
                try:
                    verts.append((float(parts[1]), float(parts[2]), float(parts[3])))
                except ValueError:
                    pass
    return [(verts[i], verts[i + 1], verts[i + 2])
            for i in range(0, len(verts) - 2, 3)]


def weld(triangles):
    """Weld coincident vertices. Returns (vertices, faces[3-int tuples])."""
    lookup = {}
    vertices = []
    faces = []
    for tri in triangles:
        face = []
        for v in tri:
            key = (round(v[0], WELD_DECIMALS),
                   round(v[1], WELD_DECIMALS),
                   round(v[2], WELD_DECIMALS))
            idx = lookup.get(key)
            if idx is None:
                idx = len(vertices)
                lookup[key] = idx
                vertices.append(key)
            face.append(idx)
        faces.append(tuple(face))
    return vertices, faces


# --- 3MF writing ------------------------------------------------------------
def mesh_xml(vertices, faces, mat_index, color_group_id):
    out = ["<mesh><vertices>"]
    for x, y, z in vertices:
        out.append(f'<vertex x="{x:g}" y="{y:g}" z="{z:g}"/>')
    out.append("</vertices><triangles>")
    props = (f'pid="{color_group_id}" p1="{mat_index}" '
             f'p2="{mat_index}" p3="{mat_index}"')
    for a, b, c in faces:
        out.append(f'<triangle v1="{a}" v2="{b}" v3="{c}" {props}/>')
    out.append("</triangles></mesh>")
    return "".join(out)


def model_xml(base_mesh, label_mesh, base_color, label_color):
    # Deduplicated palette: each distinct colour gets one <m:color> slot.
    palette = []
    for c in (base_color, label_color):
        if c not in palette:
            palette.append(c)
    base_idx = palette.index(base_color)
    label_idx = palette.index(label_color)
    colors = "".join(f'      <m:color color="{c}FF"/>\n' for c in palette)
    return (
        '<?xml version="1.0" encoding="UTF-8"?>\n'
        f'<model unit="millimeter" xml:lang="en-US" xmlns="{CORE_NS}"'
        f' xmlns:m="{MATERIAL_NS}" requiredextensions="m">\n'
        '  <resources>\n'
        f'    <m:colorgroup id="{COLOR_GROUP_ID}">\n'
        + colors +
        '    </m:colorgroup>\n'
        # The object-level pid/pindex is the default property for triangles
        # that omit their own; lib3mf warns if a mesh uses triangle properties
        # without one, so set it too (matching the triangle values).
        f'    <object id="2" type="model" name="base"'
        f' pid="{COLOR_GROUP_ID}" pindex="{base_idx}">'
        + mesh_xml(base_mesh[0], base_mesh[1], base_idx, COLOR_GROUP_ID) +
        '</object>\n'
        f'    <object id="3" type="model" name="labels"'
        f' pid="{COLOR_GROUP_ID}" pindex="{label_idx}">'
        + mesh_xml(label_mesh[0], label_mesh[1], label_idx, COLOR_GROUP_ID) +
        '</object>\n'
        '  </resources>\n'
        '  <build>\n'
        '    <item objectid="2"/>\n'
        '    <item objectid="3"/>\n'
        '  </build>\n'
        '</model>\n'
    )


CONTENT_TYPES_XML = (
    '<?xml version="1.0" encoding="UTF-8"?>\n'
    f'<Types xmlns="{CT_NS}">\n'
    '  <Default Extension="rels"'
    ' ContentType="application/vnd.openxmlformats-package.relationships+xml"/>\n'
    '  <Default Extension="model"'
    ' ContentType="application/vnd.ms-package.3dmanufacturing-3dmodel+xml"/>\n'
    '</Types>\n'
)

RELS_XML = (
    '<?xml version="1.0" encoding="UTF-8"?>\n'
    f'<Relationships xmlns="{PKG_REL_NS}">\n'
    f'  <Relationship Target="/3D/3dmodel.model" Id="rel0"'
    f' Type="{MODEL_REL_TYPE}"/>\n'
    '</Relationships>\n'
)


def write_3mf(path, base_mesh, label_mesh, base_color, label_color):
    model = model_xml(base_mesh, label_mesh, base_color, label_color)
    with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED) as z:
        z.writestr("[Content_Types].xml", CONTENT_TYPES_XML)
        z.writestr("_rels/.rels", RELS_XML)
        z.writestr("3D/3dmodel.model", model)


# --- OpenSCAD rendering -----------------------------------------------------
def render(openscad, scad, part, out_stl, model_dir, defines=()):
    env = dict(os.environ)
    env["OPENSCADPATH"] = str(model_dir) + (
        os.pathsep + env["OPENSCADPATH"] if env.get("OPENSCADPATH") else "")
    cmd = [openscad, "-o", str(out_stl), "-D", f'part="{part}"']
    for d in defines:
        cmd += ["-D", d]
    cmd.append(scad.name)
    print(f"  $ (cwd={model_dir}) {' '.join(cmd)}")
    proc = subprocess.run(cmd, cwd=str(model_dir), env=env,
                          stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                          text=True)
    output = proc.stdout or ""
    for line in output.splitlines():
        if line.startswith(("ERROR:", "Assertion")):
            print(f"  {line}", file=sys.stderr)
    if proc.returncode != 0:
        fail(f"openscad failed for part={part!r} (exit {proc.returncode})")
    # OpenSCAD 2021.01 exits 0 even when an assert fires: scan for ERROR lines.
    if any(line.startswith("ERROR:") for line in output.splitlines()):
        fail(f"openscad reported an error for part={part!r} (see above)")


# --- main -------------------------------------------------------------------
def parse_args(argv):
    p = argparse.ArgumentParser(
        description=__doc__,
        formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--input", type=Path, default=Path("rack.scad"),
                   help="OpenSCAD model (default: rack.scad)")
    p.add_argument("--output", type=Path, default=Path("rack_2color.3mf"),
                   help="3MF output (default: rack_2color.3mf)")
    p.add_argument("--base-color", default=DEFAULT_BASE_COLOR,
                   help=f"base hex colour (default: {DEFAULT_BASE_COLOR})")
    p.add_argument("--label-color", default=DEFAULT_LABEL_COLOR,
                   help=f"label hex colour (default: {DEFAULT_LABEL_COLOR})")
    p.add_argument("--openscad", default=None,
                   help="openscad executable (default: found on PATH)")
    p.add_argument("--keep", action="store_true",
                   help="keep the intermediate base/labels STLs")
    p.add_argument("--define", action="append", default=[], metavar="KEY=VALUE",
                   help="extra OpenSCAD -D definition passed to every render "
                        "(repeatable; e.g. --define 'chamfer=0')")
    p.add_argument("--reuse", action="store_true",
                   help="skip the base render when its STL is newer than "
                        "rack.scad and cylinders.scad")
    return p.parse_args(argv)


def main(argv=None):
    args = parse_args(argv if argv is not None else sys.argv[1:])
    base_color = norm_color(args.base_color, "--base-color")
    label_color = norm_color(args.label_color, "--label-color")

    openscad = args.openscad or find_on_path("openscad")
    if not openscad:
        fail("openscad not found on PATH; pass --openscad")
    if not args.input.is_file():
        fail(f"input model not found: {args.input}")
    model_dir = args.input.resolve().parent
    rack = args.input.resolve()

    out = args.output
    out.parent.mkdir(parents=True, exist_ok=True)
    base_stl = out.with_name(out.stem + "_base.stl")
    labels_stl = out.with_name(out.stem + "_labels.stl")

    cylinders = model_dir / "cylinders.scad"

    def up_to_date(stl):
        if not args.reuse or not stl.is_file():
            return False
        newest_src = rack.stat().st_mtime
        if cylinders.is_file():
            newest_src = max(newest_src, cylinders.stat().st_mtime)
        return stl.stat().st_mtime >= newest_src

    if up_to_date(base_stl):
        print(f"reusing base STL: {base_stl}")
    else:
        print("rendering base (CGAL, ~2 min; chamfer has two Minkowski sums)...")
        render(openscad, rack, "base", base_stl, model_dir, args.define)
    print("rendering labels (fast)...")
    render(openscad, rack, "labels", labels_stl, model_dir, args.define)

    base_tris = parse_stl(base_stl)
    label_tris = parse_stl(labels_stl)
    base_mesh = weld(base_tris)
    label_mesh = weld(label_tris)
    print(f"base:   {len(base_tris)} triangles, {len(base_mesh[0])} welded vertices")
    print(f"labels: {len(label_tris)} triangles, {len(label_mesh[0])} welded vertices")

    write_3mf(out, base_mesh, label_mesh, base_color, label_color)
    print(f"wrote {out}  (base {base_color}, label {label_color})")

    if not args.keep:
        for stl in (base_stl, labels_stl):
            try:
                stl.unlink()
            except FileNotFoundError:
                pass
    else:
        print(f"kept {base_stl} and {labels_stl}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
