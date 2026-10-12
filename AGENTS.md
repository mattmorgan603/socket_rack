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
- **Row 1 (front) is front-aligned**: every hole's front edge sits at `front_margin` from
  the row's front edge. **Row 2 (back) is rear-aligned**:
  every hole's rear edge sits at `back_margin` from the row's rear edge `D`.
- **Each row spans the full rack length** (`spread_rows`, default on). Row length is set
  by the *widest* row's natural packing (`row_max_hole + gap` per row); every other row
  then takes its pitch from the space available, so all rows finish flush with
  `end_margin` at both ends. Without this a row of six 18.8 mm holes packed at 21.8 mm
  pitch is only 128 mm wide inside a 178 mm rack, and being centred it leaves ~25 mm of
  dead space at each end. Set `spread_rows = false` (or `--no-spread`) for the old
  tight-packing behaviour. A single-socket row cannot be stretched (no gap to grow) and
  is simply centred.
  - `L` is unchanged by spreading — only the narrower row grows into space that was
    already allocated, so no rack gets longer.
  - `csv_to_scad.py` mirrors this in `check_fit()` (with `--no-spread`), or the label-fit
    warnings would describe the old spacing.
- **Slanted inter-row riser**: the line through row 1's two end-hole back edges (slope
  `wall_b`), shifted back so every row-1 hole clears it by `back_margin`. Row 2's front
  edge is this line, and row 2's front strip follows it. `D` is set so
  row 2's front-most hole starts a full `front_margin` behind it. Verify against the
  exported STL — echo probes can pass while the render is wrong.
- **Serpentine placement kept**: row 1 fills right→left, row 2 left→right, so each row's
  smallest hole is on its leading side. Positions, hole
  diameters and labels all index through `row_index(i, k)` — change row ordering ONLY by
  editing that one function.
- Holes are blind pockets bottoming on **one common plane** (`z = floor_thickness`), so
  seat material is identical everywhere.
- **Flat front strip + raised labels**: a level strip `front_margin` deep runs along each
  row's front edge, in front of the holes. Labels are **raised** `label_rise` (0.5 mm)
  proud of that strip, extruded along +Z from `-label_sink`; the small sink keeps each
  glyph bonded to the base rather than sharing a coplanar face. There is **no ramp** —
  rows are flat-topped prisms, so the front edge is a plain box edge and the existing
  chamfer bevels it like any other. Row 2's strip is slanted in plan (it follows
  `wall_y`) but flat in Z, so its labels need no rotation.
  - **`front_margin = label_size + 2 * chamfer`, not a hand-picked number.** Size a
    `text()` glyph by its **em box**, which is ≈ `label_size` — *not* the cap height. A
    strip sized on cap height leaves every label overhanging the front chamfer.
  - `front_margin` is defined **after** `chamfer` because OpenSCAD ignores forward
    references: a variable used before its assignment evaluates to `undef`.
- **Explicit layout (optional)**: give the CSV `row` and `order` columns to choose which
  row each socket goes in and its order within it — needed when diameter order is not the
  order you want (a 9/16 socket can be wider than a 1/2). See the layout section below.
- **Chamfer**: `chamfer` (default 0.8 mm, 0 = off) puts a 45° bevel on every convex edge
  — tier tops, risers, outer verticals, and the front-strip edges — while the **base
  perimeter and the hole openings stay sharp**. Implemented in `chamfered_block()` as a
  morphological opening (two `minkowski` sums with an octahedron kernel) of the block
  first extended straight down, so the base is never an edge; holes/labels are cut
  afterwards, so their rims stay sharp. Concave edges are left sharp (opening is
  anti-extensive). Only done to the block, but it makes full CGAL renders slow.

**Key parameters** (all in `units`): `rows` (1 or 2), `first_row_height`, `row_step`,
`gap`, `clearance` (added to hole Ø, 0 = exact), `floor_thickness`, `back_margin`,
`front_margin`, `label_size`, `label_rise`, `label_sink`, `chamfer`, `part`, `$fn`.

## Choosing the socket layout (automatic or explicit)

The generator sorts by diameter and the model picks a contiguous split by default. When
that is not the layout you want, add `row` and `order` to the CSV:

```csv
diameter,label,row,order
0.965,9/16,1,1
0.885,3/8,1,2
0.885,7/16,1,3
```

- `row` (1 or 2) switches the model to **explicit** layout: the generator emits
  `data_layout = "explicit"` and `rack_rows = [[0,1,2],[3,4,5]]` (indices into
  `rack_data`). **Without `row` the output is byte-identical to the automatic layout**,
  so existing CSVs are unaffected.
- `order` sets position within the row; rows keep CSV order if it is omitted.
  **Serpentine still applies on top** — even rows (front = 0) fill right-to-left — so
  `order` is *data* order, and the front row reads right-to-left physically.
- **Rules, all enforced with a clear error:** `row` must be 1 or 2, given for every
  socket or none, and both rows must be non-empty. `order` is all-or-nothing per row and
  unique within it — a partial order has no single sensible meaning, so it is rejected
  rather than guessed at.
- `rack.scad` replaces the old contiguous-range model (`row_lo`/`row_hi`/`split`) with
  explicit index lists in `row_data()`. `split` reports `-1` in explicit mode; the
  automatic split is retained but dormant. The `sorted_asc` assert applies **only** to
  automatic layouts.
- **Watch `wall_b`.** The riser slope comes from row 1's two **end** holes, so an
  explicit layout can make it much steeper than the ~0.04 automatic layout gives,
  visibly skewing the back row. The model warns above 0.15 and names the two sockets
  responsible. Put a small socket at each end of row 1 to flatten it.
- `check_fit()` in the generator mirrors the explicit layout, so label-fit warnings
  describe the real model. Update it alongside `rack.scad` if the layout rules change.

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
python3 tools/build.py --rows 1             # force a single row
python3 tools/build.py --no-spread          # pack rows at their own pitch instead
python3 tools/build.py --stl                # also write other_sockets.stl (single colour)
python3 tools/build.py --reuse              # fast dev loop (implies --keep)
python3 tools/build.py --units mm -q        # mm data, quiet, just the result
```

- **`--rows 1|2`** forces the row count. Without it the model decides (2 whenever the
  data allows). It is threaded to **every** render — the tile query, both 3MF parts and
  the STL — via one shared defines list, so a flag cannot be applied to one path and
  missed on another. It is also passed to the generator as `--rows`, so the label-fit
  warnings are computed for the layout actually being built.
  - A single row is much longer, so it will usually trip the tile split (the 8-socket
    3/8 set goes 128mm -> 269mm and splits in two).
  - Two model fixes were needed to make `rows=1` work at all. Both were the same
    reversed-range trap: `[0 : row_count(1) - 1]` with an empty row 2 evaluates as
    `[0,-1]`, not empty, which indexed off the end and left `D` **undef** (49 warnings,
    `depth=undef`). `row_holes()`, `row_data()` and `D` are now guarded.
  - With no second row, row 1's back edge goes straight back to `D` instead of following
    the slanted `wall_y` line. That line is the *shared* boundary with row 2; reusing it
    alone made a single-row rack a wedge tapering along its length.

- **`--stl` also writes `<stem>.stl`**, a single-colour `part="all"` render (base with
  the raised labels fused). Use it when the consumer cannot read 3MF: **f3d 2.2.x has no
  3MF reader at all** and rejects the file with *"not a file of a supported file format"*,
  even though the 3MF is valid. The 3MF remains the primary artefact — it is the
  two-colour one, and Bambu Studio / OrcaSlicer read it. The STL is single colour.
- `--stl` follows the tile split: a multi-tile rack writes one STL per tile, named to
  match its 3MF (`<stem>_tile1of2.stl`, …).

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
- **Never run two builds of different CSVs at the same time.** `cylinders.scad` is a
  single fixed-name file that every build writes, so a concurrent build of another CSV
  overwrites the data mid-render and each build silently picks up the other's sockets.
  The symptom is baffling and does not look like a race — e.g. `tile must be 0, -1, or
  1..1` when the rack you asked for plainly needs two tiles. `build.py` now detects the
  file changing under it and fails with that explanation, but the fix is to serialise
  builds (or copy the tree and build there).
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

## Two-colour 3MF export (base + raised labels)

Single-colour output is unchanged. The model exposes an export selector:

```scad
/* [Export] */
part = "all";   // "all" | "base" | "labels" | "colored" | "info"
```

- `part="all"` (default) — base **plus the raised labels**, fused. This is the single-colour
  printable: the labels are part of the solid, so a one-colour print still shows the text.
- `part="base"` — the bare base, **no labels**. Used by the two-colour 3MF, which pairs
  it with `part="labels"`; the label geometry must appear in exactly one of the two
  meshes or it renders twice. (It is *not* identical to `part="all"` any more.)
- `part="labels"` — the raised text only, skipping `chamfered_block()` so it
  renders fast.
- `part="info"` — a 1 mm cube plus the layout `echo()`s; used by `tools/build.py` to
  read the tile count cheaply. Not a printable part.
- `part="colored"` — base + labels together wrapped in `color()` for a **PNG preview
  only** (`base_color`/`label_color` params). `color()` is respected by OpenSCAD's
  preview (OpenCSG) but **ignored by `--render`** (CGAL), which renders everything the
  default yellow, so a coloured PNG must be a preview. Note the preview does not
  evaluate Minkowski — pass `-D 'chamfer=0'` to keep the geometry correct with sharp
  edges, or better, colour the already-chamfered meshes via `import()` (see below).

The labels are **raised**, not recessed: `rack_labels_solid()` extrudes each glyph from
`-label_sink` to `label_rise` along +Z. There is no recess to cut and no flush inlay, so
`rack_labels_cut()` is gone. The two-colour export still works unchanged — it renders
`part="base"` and `part="labels"` separately and welds them — and the slight overlap from
`label_sink` is what bonds the two colour groups (a flush, coplanar inlay is the thing
that risks delaminating).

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

### What Bambu Studio says when it opens one (both are expected)

- **"The 3mf file has invalid config, load geometry data only"** — *not a defect in this
  file.* Bambu wants a slicer project (printer, filament, per-extruder settings) and a
  geometry-only 3MF has none, so it warns and loads the geometry only. Every non-Bambu
  3MF gets this (tracked as bambu/BambuStudio#11927, "Valid geometry-only 3MF files show
  'invalid config'"). It prints with whatever settings are selected in the app. Suppress
  it only by embedding a full Bambu project, which this stdlib-only packer cannot do.
- **"This file contains several objects positioned at multiple heights..."** — because
  the base and the labels are two `<object>`s and the labels sit proud of the base, so
  Bambu asks whether to treat them as one object with parts. Answering the question is
  fine; both meshes and both colours load either way.
  - Collapsing them into one object with `<part>`/`<m:partoid>` would remove the prompt,
    but **every** part-based layout was tested against the system lib3MF 1.8.1 and
    rejected with `Invalid Element in namespace` (plain `<part>`, `m:partoid`, and the
    pure-container form alike). The two-object layout is the one that validates with 0
    warnings, so it stays. Revisit only with a newer lib3mf.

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
