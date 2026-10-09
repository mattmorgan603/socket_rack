# AGENTS.md

## What this project is

Craftsman SAE impact socket rack. Data pipeline:

`craftsman_sae_impact.csv` → `tools/csv_to_scad.py` → `cylinders.scad`
(generated) → `rack.scad`

All commands below run from this directory. Requires OpenSCAD (`openscad` on
`PATH`) and Python 3 (standard library only).

## Rack model

**Workflow — always regenerate first, then render:**

```sh
python3 tools/csv_to_scad.py --units inch -o cylinders.scad craftsman_sae_impact.csv
```

- Data is authored in **inches** (SAE impact socket diameters), so `rack.scad` uses
  `units = "inch"` and the generator must be run with `--units inch`; output is kept as
  `cylinders.scad` so `include <cylinders.scad>` resolves under `OPENSCADPATH`.
- Editing the CSV without regenerating silently renders **stale data** — only the
  `--units` mismatch is assert-checked, not content freshness. Run the generator first, always.
- The generator **sorts cylinders smallest→largest diameter** (stable for ties) before
  emitting, so CSV order doesn't matter. `rack.scad` asserts the generated data is sorted.
- CSV format: header `diameter,label`, one cylinder per line, `#` comments allowed.
  Labels may be empty. `--units mm|inch` must match `units` in `rack.scad`.
- The generator also prints **label-fit warnings** (approx. text width vs. pitch / ramp
  slant). OpenSCAD has no text metrics, so these warnings are the only fit check there is.

**Geometry decisions (chosen deliberately — don't "fix" without asking):**
- **At most 2 rows.** The ascending-sorted data is split **contiguously** at the point
  that minimises `max(row1_width, row2_width)` (which minimises overall length); counts
  are free, and both rows must be non-empty.
- **Row 1 (front) is front-aligned**: every hole's front edge sits at `ramp_depth` from
  the row's front edge (holes start at the ramp crest). **Row 2 (back) is rear-aligned**:
  every hole's rear edge sits at `back_margin` from the row's rear edge `D`.
- **Even per-row pitch** = `row_max_hole + gap`; row width =
  `(count-1)×pitch + half of each end hole`. `L = max(row widths) + 2×end_margin`; each
  row centred in `L`. Side walls and row 2's rear face are straight; base is flat.
- **Slanted inter-row riser**: the line through row 1's two end-hole back edges (slope
  `wall_b`), shifted back so every row-1 hole clears it by `back_margin`. Row 2's front
  edge is this line, and row 2's front ramp follows it (a skewed plane). `D` is set so
  row 2's front-most hole starts at the ramp crest. Verify all of this against the
  exported STL — echo probes can pass while the render is wrong.
- **Serpentine placement kept**: row 1 fills right→left, row 2 left→right, so both ramps
  taper the same way and each row's smallest hole is on its leading side. Positions, hole
  diameters and labels all index through `row_index(i, k)` — change row ordering ONLY by
  editing that one function.
- Holes are blind pockets bottoming on **one common plane** (`z = floor_thickness`), so
  seat material is identical everywhere.
- **Ramps + labels**: a `ramp_depth × ramp_rise` ramp (≈21°, default 8×3 mm) runs along
  each row's front edge. Labels are **engraved** (recessed by `engrave_depth`) into the
  ramp — single colour, no raised text. Row 2's ramp is the skewed plane on the wall.
  For two colours the recess is filled by a **flush inlay** (`part="labels"`); see the
  export section below.
- **Chamfer**: `chamfer` (default 0.8 mm, 0 = off) puts a 45° bevel on every convex edge
  — tier tops, risers, outer verticals, **and the ramp edges** — while the **base
  perimeter and the hole openings stay sharp**. Implemented in `chamfered_block()` as a
  morphological opening (two `minkowski` sums with an octahedron kernel) of the block
  first extended straight down, so the base is never an edge; holes/labels are cut
  afterwards, so their rims stay sharp. Concave edges are left sharp (opening is
  anti-extensive). Only done to the block, but it makes full CGAL renders slow.

**Key parameters** (all in `units`): `rows` (1 or 2), `first_row_height`, `row_step`,
`gap`, `clearance` (added to hole Ø, 0 = exact), `floor_thickness`, `back_margin`,
`ramp_depth`, `ramp_rise`, `label_size`, `engrave_depth`, `chamfer`, `part`, `$fn`.

## Splitting into printable tiles (dry-fit dovetails)

A rack too long for the bed is cut into `n_tiles` pieces that dry-fit together. The
layout, the joint, and the selector all live in `rack.scad`:

```scad
/* [Split into printable tiles] */
max_tile = from_mm(250);         // max tile length (0 = never split)
joint_len = from_mm(15);         // solid rib added between sockets at each seam
joint_clearance = from_mm(0.2);  // dovetail fit clearance (dry fit)
dovetail_angle = 30;             // dovetail flank angle (deg) from the split axis
tile = 0;                        // 0 = assembled; 1..n_tiles = one tile; -1 = all tiles
tile_gap = from_mm(5);           // spacing between laid-out tiles (tile = -1)
```

- **`clearance` is per-hole, on diameter** (default 1.0 mm, i.e. 0.5 mm radial slop on
  every socket, so a slightly undersize or out-of-round socket still drops in). It is
  independent of `gap`, which is the *edge-to-edge* material between adjacent holes
  (default 3 mm, though the realised minimum is larger because pitch is set by the
  row's largest hole). Raising `clearance` is cheap: 0.4 → 1.2 mm lengthens the rack by
  only 6.4 mm and can even create more shared seams. Check the fit in the slicer, not
  from the STL — the mesh only records nominal + clearance.
- **Only length is constrained.** `max_tile` bounds X; the rack's depth (~92 mm) and
  height are never binding, so there is no Y/Z splitting. `max_tile` stays at 250 mm
  rather than a full 256 mm bed to leave margin for skirt/brim.
- **Every row shares ONE seam x.** A seam inserts `joint_len` of solid rib into a gap
  between two sockets, so for the rib to exist — and for no socket to be bisected — the
  seam must fall in a gap of *every* row. Rows have different pitches, so their gaps do
  not line up. `cands` is every row's gap centres filtered to those that lie in a gap of
  all rows (`seam_legal`), and `pick_cut` takes the candidate nearest an evenly spaced
  target while leaving enough candidates for the remaining cuts. The smallest `n` whose
  widest tile fits `max_tile` wins.
  - **Do not let each row pick its own seam.** That was the original bug: rows landed on
    different gap centres (142.42 mm vs 160.14 mm), so every tile came out as a *step*
    rather than a rectangle and the joint was two offset planes. All rows now share the
    seam, so a tile is one clean rectangle.
  - Trade-off: shared gaps are rare, so this can force a lopsided split (this CSV gives
    116/172 mm against a 250 mm limit). That is deliberate — the alternative silently
    produces stepped, non-interchangeable tiles.
  - The assembled rack is `n_joints × joint_len` longer than the unsplit one.
- **The joint.** Each seam's rib is a full-height, hole-free block, so a dovetail cutter
  runs all the way through in Z and the tiles **slide together vertically** — you lift
  one tile on top of the other and drop it in. The joint resists lengthwise pull, not
  lifting. Because the seam x is shared, the dovetail is still built per row (they sit at
  different depths) but all at that one x, i.e. the joint is a single plane. The tenon is
  always on the **lower-x** tile (`g == j` adds it, `g == j+1` cuts the groove), so tiles
  alternate male/female. Verified fit at the default clearance: tenon head ±7.0 mm vs
  groove ±7.2 mm, and tenon reach 6.5 mm vs groove 6.7 mm — 0.2 mm all round.
- **`tile` selector.** `0` (default) is the assembled rack — unchanged output, so short
  CSVs are unaffected. `1..n_tiles` is one printable piece. `-1` lays every tile out
  left-to-right with `tile_gap` between them (doesn't fit any bed as a whole; useful for
  a single preview/export of all parts).

**Three traps in `tile_region()`/seam picking. All produce a *plausible* render — the
only way to catch them is to measure the exported STL:**

- `linear_extrude` must wrap a **single** 2D child. Extruding a `for` loop (or a
  `union()` of several 2D shapes) yields `ERROR: The given mesh is not closed!` — it
  renders 16 facets and no solid. Hence: union the rows in 2D, extrude once.
- **Clip in x only.** `wall_y(x)` is a *sloped* line, so clipping row 0 to a constant
  `y = wall_y(xr)` (evaluated at the tile's right edge) truncates row 0 along its whole
  length and opens a ~2.7 mm gap to row 1. Each tile then renders as **two separate
  solids** that never join up — and every per-triangle check still passes, because each
  piece is individually closed and watertight. Let each row's own polygon define its y
  extent; the two polygons already meet exactly along `wall_y(x)`.
- A plain 2D union of the two rows can leave a coincident shared edge, which survives
  into the mesh as an **edge used 4×** (non-manifold; CGAL reports `Simple: no` while the
  render still "succeeds"). Check with an edge-use count, not just the absence of `ERROR`.

**Verify tiles by measuring them, not by eyeballing the render.** A connected-component
count on the exported STL is the check that catches the split-in-two bug above: watertight
and non-overlapping are both satisfied by two disjoint lumps. Also compare the sum of the
tile volumes against the unsplit rack — they should agree to within the dovetail clearance
(~0.05% here). CGAL's own `Volumes:` count is a quick proxy: 2 = one solid, 3 = two.

`part="info"` is a fast metadata branch (a 1 mm cube — no chamfer, no CGAL work) that
echoes `split: N tile(s)`. `tools/build.py` reads that line to decide how many 3MFs to
write; see below.

## Command-line build (one command)

`tools/build.py` is the entry point: it regenerates `cylinders.scad` from the CSV,
then writes the two-colour 3MF **beside the CSV, named after it**
(`craftsman_sae_impact.csv` -> `craftsman_sae_impact.3mf`).

```sh
python3 tools/build.py                      # default CSV -> craftsman_sae_impact.3mf
python3 tools/build.py other_sockets.csv    # -> other_sockets.3mf (beside that CSV)
python3 tools/build.py --reuse              # fast dev loop (implies --keep)
python3 tools/build.py --units mm -q        # mm data, quiet, just the result
```

- Output is always `<csv stem>.3mf` next to the CSV. A full build is ~2.5 min
  (the base render's two Minkowski sums dominate); with `--reuse` an unchanged
  base STL is kept and the rebuild is ~30 s. `--reuse` implies `--keep`, so the
  intermediate `<stem>_base.stl` / `_labels.stl` stay beside the CSV.
- **When the rack is longer than the bed it is split, and one 3MF is written per tile**:
  `<stem>_tile1of2.3mf`, `<stem>_tile2of2.3mf`, … The tile count comes from the model
  itself (the `part="info"` branch, see the tiling section), so the tool never has to
  guess. Each tile repeats the base render's Minkowski sums, so a 2-tile build is
  roughly 2× a single one. Pass `--define max_tile=0` to force one piece, or
  `--define max_tile=NN` to change the limit (in model units, i.e. inches).
- `--units` (default `inch`) is forced on **both** the generator and `rack.scad`
  (`-D units=...`), so the data file and the model can never disagree.
- `cylinders.scad` (the fixed-name file `rack.scad` includes) is only rewritten
  when its contents actually change, so `--reuse` is not defeated by a bumped
  mtime.
- Colour overrides: `--base-color` / `--label-color`; anything else goes through
  as a repeatable `--define KEY=VALUE` (e.g. `--define chamfer=0`).
- The result is validated automatically with `validate_3mf.py`; that step is
  skipped (without failing) if the system lib3mf is not present.
- Runs from any directory (paths are derived from the script; the default CSV is
  resolved against the project dir). `-q` silences everything but the result.

## Two-colour 3MF export (base + engraved text inlay)

Single-colour output is unchanged. The model exposes an export selector:

```scad
/* [Export] */
part = "all";   // "all" | "base" | "labels" | "colored" | "info"
```

- `part="all"` (default) — base with empty engraved recesses; identical geometry to the
  single-colour model.
- `part="base"` — the same base alone (identical mesh to `part="all"`).
- `part="labels"` — the positive text inlay only, skipping `chamfered_block()` so it
  renders fast.
- `part="info"` — a 1 mm cube plus the layout `echo()`s; used by `tools/build.py` to
  read the tile count cheaply. Not a printable part.
- `part="colored"` — base + inlay together wrapped in `color()` for a **PNG preview
  only** (`base_color`/`label_color` params). `color()` is respected by OpenSCAD's
  preview (OpenCSG) but **ignored by `--render`** (CGAL), which renders everything the
  default yellow, so a coloured PNG must be a preview. Note the preview does not
  evaluate Minkowski — pass `-D 'chamfer=0'` to keep the geometry correct with sharp
  edges, or better, colour the already-chamfered meshes via `import()` (see below).

The inlay is **flush**: `rack_labels_cut()` subtracts text solids extruded
`engrave_depth + 0.2` (overshoot so the difference is clean), while
`rack_labels_inlay()` extrudes exactly `engrave_depth` from `-engrave_depth` to `0`
along the ramp normal, so the inlay fills each recess exactly with its top face
coplanar with the ramp. Both variants share one placement routine
(`rack_labels(extrude_h)`), so alignment is automatic.

Build the coloured 3MF with the stdlib-only packer:

```sh
python3 tools/make_colored_3mf.py --keep
python3 tools/make_colored_3mf.py --reuse --keep        # skip an up-to-date base render
python3 tools/make_colored_3mf.py --output craftsman_sae_impact.3mf
```

- Renders `part="base"` and `part="labels"` via `openscad -D 'part=...'` from the model
  dir with `OPENSCADPATH` set (so `include <cylinders.scad>` resolves), parses both STLs
  (ASCII/binary auto-detected), welds coincident vertices, and writes one 3MF (ZIP +
  deflate) with no third-party deps. (OpenSCAD 2021.01 cannot write coloured 3MF itself:
  `color()` is preview-only and export merges to one uncoloured mesh; doing the merge in
  the tool keeps it dependency-free — no lib3mf/third-party install.)
- **Colour encoding — the part that has to match the slicer, not just the spec.** The
  file declares the 3MF *Materials and Properties* extension (`xmlns:m` +
  `requiredextensions="m"`) and carries a single `<m:colorgroup>` (id `1000`). Every
  `<triangle>` references its colour with **`pid="1000" p1/p2/p3=<index>`**, and each
  `<object>` also sets the default `pid="1000" pindex=<index>`. Defaults: base
  `#9AA0A6` at index 0, label `#FF6F00` at index 1 (`--base-color`/`--label-color`;
  the palette is de-duplicated if the two colours match).
  - This is deliberate: **Bambu Studio builds its "Standard 3MF Import colour" dialog
    from per-triangle `pid` references**, so an object-level `pindex` over core
    `<basematerials>` alone (the earlier encoding) loses the colours in Bambu. The
    per-triangle `pid`/`p1`/`p2`/`p3` + `<m:colorgroup>` form is what Bambu (and
    OrcaSlicer's object-colour mapping) actually read.
  - The object-level `pid`/`pindex` is *also* required: lib3mf warns
    `A MeshObject with triangle-properties is missing a default property` without it
    (verified by loading the file through the system `lib3MF.so` with Python `ctypes`).
    With both, lib3mf 1.8.1 reads the file with **0 warnings**.
- The **base render still runs the chamfer's two Minkowski sums (~2 min)**; the labels
  render is seconds-to-a-minute. Don't run two heavy renders concurrently. `--reuse`
  skips the base render when its STL is newer than `rack.scad`/`cylinders.scad`.
- Intermediate STLs are `<output stem>_base.stl` / `_labels.stl`, deleted unless
  `--keep`.
- **Validate before shipping:** `python3 tools/validate_3mf.py <file.3mf>` loads the
  file through the system `lib3MF.so` (the same reader the slicers embed) and exits
  non-zero on any read error or warning. It exists because a file can be spec-plausible
  yet still get a lib3mf warning the slicers care about (see the default-property note
  above). Exits 2 if lib3mf isn't installed.

### Coloured PNG preview

OpenSCAD 2021.01 can't show the chamfer and the colours in one pass (`--render` drops
`color()`; the preview skips Minkowski). To get a fully shaded, **chamfered** coloured
image, colour the two already-exported meshes in preview — no Minkowski in the tree:

```sh
cat > /tmp/render_2color.scad <<'EOF'
color("#9AA0A6") import("craftsman_sae_impact_base.stl",   convexity=10);
color("#FF6F00") import("craftsman_sae_impact_labels.stl", convexity=10);
EOF
DISPLAY=:10.0 openscad -o craftsman_sae_impact.png \
  --imgsize=3200,2000 --camera=0,0,0,55,0,25,150 \
  --projection=o --viewall --autocenter /tmp/render_2color.scad
```

Fast (~1 s). Run `python3 tools/build.py --reuse` first so the `<stem>_base.stl` /
`<stem>_labels.stl` files exist (`--reuse` keeps them). The labels are small at
full-rack framing, so crop the label band for a legible detail image.
