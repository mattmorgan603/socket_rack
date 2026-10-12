// Parametric stepped rack for cylinders.
//
// Data flow:
//     craftsman_sae_impact.csv --(tools/csv_to_scad.py)--> cylinders.scad --> included below
// Regenerate after editing the CSV:
//     python3 tools/csv_to_scad.py --units inch -o cylinders.scad craftsman_sae_impact.csv
//
// All dimensions are authored in the unit given by `units` ("mm" or "inch").
// Exports are pre-scaled to millimeters: STL/3MF carry no units and slicers
// assume mm, so an inch-authored model must be scaled by 25.4 on export.
//
// Geometry summary (2-row redesign):
//   - at most 2 rows; the ascending-sorted data is split contiguously at the
//     point that minimises the overall length (i.e. minimises max row width)
//   - row 1 (front) holes are FRONT-aligned: every hole's front edge sits at the
//     same distance (front_margin) from the row's front edge
//   - row 2 (back) holes are REAR-aligned: every hole's rear edge sits at the same
//     distance (back_margin) from the row's rear edge
//   - each row uses one even pitch = row_max_hole + gap (its largest hole sets the
//     spacing for the whole row), so a row's width = (count-1)*pitch + half of
//     each end hole
//   - the riser between the two tier tops is SLANTED in plan: its line is parallel
//     to the line through row 1's two end-hole back edges, shifted back so every
//     row-1 hole clears it by back_margin
//   - a flat margin strip (front_margin deep) runs along each row's front edge;
//     row 2's strip follows the slanted wall in plan
//   - labels are RAISED (label_rise proud) from that strip
//   - serpentine placement: row 1 fills right-to-left, row 2 left-to-right, so
//     same leading side and each row's smallest hole is on its
//     leading side
//   - vertical blind holes bottoming on ONE common plane (z = floor_thickness)
//   - chamfer: every convex edge (including the ramp edges) gets a 45 deg bevel
//     EXCEPT the base perimeter and the hole openings. Implemented as a
//     morphological opening of the block (before holes/labels are cut).

include <cylinders.scad>;

/* [Setup] */
units = "inch";                  // "mm" or "inch" - MUST match data_units below
rows = 2;                        // number of rows, front to back (1 or 2)
first_row_height = from_mm(20);  // top of the first (front) row above the base
row_step = from_mm(10);          // height added to each subsequent row

/* [Spacing] */
gap = from_mm(3);                // gap between adjacent holes in a row
clearance = from_mm(1.0);        // added to every hole diameter (0 = exact fit)
end_margin = gap;                // solid material left/right of the longest row
spread_rows = true;              // spread each row across the full rack length so
                                 // no row is left with dead space at its ends
                                 // (false = pack each row at its own pitch)
floor_thickness = from_mm(4);    // constant material below every hole
back_margin = from_mm(3);        // material behind row-1 holes / ahead of row-2 rear

/* [Front strip + labels] */
label_size = from_mm(4);         // font size of the labels
label_rise = from_mm(0.5);       // how far the labels stand proud of the strip
label_sink = from_mm(0.02);      // how far the label solid sinks back into the strip;
                                 // keeps it fused to the base in one colour

/* [Chamfer] */
chamfer = from_mm(0.8);          // 45 deg bevel on convex edges (0 = off)

// Flat strip in front of each row's holes, carrying the labels.
//
// Defined here, after `chamfer`, because OpenSCAD ignores forward references:
// a variable used before its assignment evaluates to undef.
//
// Sized from measurement, not estimate: a `text()` glyph at size s is about
// s deep (the font em box), NOT the cap height, so the label needs
// label_size + 2*chamfer to clear the bevel on both the front edge and the
// hole side. A narrower strip leaves the glyphs overhanging the front chamfer.
front_margin = label_size + 2 * chamfer;

/* [Split into printable tiles] */
max_tile = from_mm(250);         // max tile length (0 = never split)
joint_len = from_mm(15);         // solid rib added between sockets at each seam
joint_clearance = from_mm(0.2);  // dovetail fit clearance (dry fit)
dovetail_angle = 30;             // dovetail flank angle (deg) from the split axis
tile = 0;                        // 0 = assembled; 1..n_tiles = one tile; -1 = all tiles
tile_gap = from_mm(5);           // spacing between laid-out tiles (tile = -1)

/* [Quality] */
$fn = 96;

/* [Export] */
part = "all";                    // "all" | "base" | "labels" | "colored"
base_color = "#9AA0A6";          // base colour for part="colored" (PNG preview)
label_color = "#FF6F00";         // label colour for part="colored" (PNG preview)

// ---------------------------------------------------------------------------
function from_mm(x) = (units == "inch") ? x / 25.4 : x;

U = (units == "inch") ? 25.4 : 1;

/* [Hidden] */
assert(part == "all" || part == "base" || part == "labels" || part == "colored"
       || part == "info",
       "part must be \"all\", \"base\", \"labels\", \"colored\", or \"info\"");
assert(max_tile >= 0, "max_tile must be >= 0 (0 = never split)");
assert(joint_len > 0, "joint_len must be > 0");
assert(joint_clearance >= 0, "joint_clearance must be >= 0");
assert(dovetail_angle > 0 && dovetail_angle < 60,
       "dovetail_angle must be in (0, 60) degrees");
assert(units == "mm" || units == "inch",
       "units must be \"mm\" or \"inch\"");
assert(data_units == units,
       str("Unit mismatch: rack.scad has units=\"", units,
           "\" but cylinders.scad was generated with data_units=\"", data_units,
           "\". Regenerate with the matching --units."));
n = len(rack_data);
assert(n > 0,
       "cylinders.scad contains no cylinders - add rows to the CSV and regenerate.");

// Layout mode. "auto" (default): the generator sorted by diameter and the model
// picks the contiguous split itself. "explicit": the CSV carried row/order
// columns and rack_rows lists the data indices per row, in placement order.
layout_mode = is_undef(data_layout) ? "auto" : data_layout;
assert(layout_mode == "auto" || layout_mode == "explicit",
       str("data_layout must be \"auto\" or \"explicit\", got \"", layout_mode,
           "\"; regenerate cylinders.scad"));
explicit_layout = layout_mode == "explicit";
assert(!explicit_layout || !is_undef(rack_rows),
       "data_layout is \"explicit\" but rack_rows is missing - regenerate cylinders.scad");

function sorted_asc(i) = i >= n - 1 ? true
    : rack_data[i][0] <= rack_data[i + 1][0] && sorted_asc(i + 1);
// Only the automatic layout requires sorted data; an explicit layout is
// placed exactly as the CSV listed it.
assert(explicit_layout || sorted_asc(0),
       str("cylinders.scad is not sorted smallest-to-largest - regenerate the ",
           "data, or give every CSV row an explicit row number."));
assert(rows == 1 || rows == 2, "rows must be 1 or 2");
assert(gap >= 0, "gap must be >= 0");
assert(clearance >= 0, "clearance must be >= 0");
assert(back_margin >= 0, "back_margin must be >= 0");
assert(front_margin > 0, "front_margin must be > 0");
assert(label_rise > 0, "label_rise must be > 0");
assert(front_margin >= label_size + 2 * chamfer,
       str("front_margin (", front_margin, ") must be >= label_size + 2*chamfer (",
           label_size + 2 * chamfer, ") so raised labels clear the front bevel"));
assert(chamfer >= 0, "chamfer must be >= 0");
assert(row_step > 0, "row_step must be > 0");
assert(first_row_height > floor_thickness,
       str("first_row_height (", first_row_height, ") must exceed floor_thickness (",
           floor_thickness, ")"));
assert(rows == 1 || n >= 2,
       "a 2-row rack needs at least 2 cylinders");

function hole_d(j) = rack_data[j][0] + clearance;

// --- automatic split: contiguous, minimises max(row width) ------------------
// Only used when layout_mode == "auto"; an explicit layout brings its own rows.
function slice_width(lo, hi) =
    (hi < lo) ? 0
    : (hi - lo) * (max([for (j = [lo : hi]) hole_d(j)]) + gap)
      + (hole_d(lo) + hole_d(hi)) / 2;

function split_cost(s) = max(slice_width(0, s - 1), slice_width(s, n - 1));

function best_split(s, best_s, best_c) =
    s >= n ? best_s
    : let (c = split_cost(s))
      (c < best_c) ? best_split(s + 1, s, c) : best_split(s + 1, best_s, best_c);

// rows==1 (or a single cylinder) => everything in the front row (split = n)
// `split` is reported by the info echo and consumed by tools/build.py only for
// the automatic layout; an explicit layout reports -1.
auto_split = (rows == 1 || n <= 1) ? n : best_split(1, 1, split_cost(1));
split = explicit_layout ? -1 : auto_split;

// The data indices making up row i, left-to-right, BEFORE serpentine reversal.
// Auto: a contiguous slice of the sorted data. Explicit: rack_rows as emitted.
function row_data(i) =
    explicit_layout ? rack_rows[i]
    : row_count_auto(i) <= 0 ? []
    : i == 0 ? [for (j = [0 : row_count_auto(i) - 1]) j]
             : [for (j = [split : n - 1]) j];

function row_count_auto(i) = explicit_layout ? 0
    : max(0, (i == 0 ? split - 1 : n - 1) - (i == 0 ? 0 : split) + 1);

// serpentine: even rows (front = 0) fill right-to-left, odd rows left-to-right.
// Applied in both modes, so `order` in the CSV means data order and the
// serpentine convention still governs which end each row starts from.
// k is the left-to-right slot; maps to a global data index.
//
// The serpentine test must NOT be skipped for an explicit layout: front rows
// read right-to-left, back rows left-to-right. Reversing every row put the back
// row's order=1 at the right-hand end, the opposite of the convention.
function row_index(i, k) =
    (i % 2 == 0) ? row_data(i)[len(row_data(i)) - 1 - k]
                 : row_data(i)[k];

function row_count(i) = explicit_layout ? len(rack_rows[i]) : row_count_auto(i);
// Guarded: an empty row would otherwise build the reversed range [0:-1], which
// OpenSCAD 2021.01 evaluates as [0,-1] rather than empty and indexes off the end.
function row_holes(i) = row_count(i) == 0 ? []
    : [for (k = [0 : row_count(i) - 1]) hole_d(row_index(i, k))];
function row_max_hole(i) = row_count(i) == 0 ? 0 : max(row_holes(i));

// Natural, unstretched layout: each row packs at its own widest hole + gap.
// This decides how long the rack IS -- the widest row sets L and the rest are
// measured against it.
function pitch_natural(i) = row_max_hole(i) + gap;
function row_width_natural(i) = row_count(i) == 0 ? 0
    : row_count(i) == 1 ? row_holes(i)[0]
    : (row_count(i) - 1) * pitch_natural(i)
      + (row_holes(i)[0] + row_holes(i)[row_count(i) - 1]) / 2;

max_row_width_natural = max([for (i = [0 : rows - 1]) row_width_natural(i)]);
L_base = max_row_width_natural + 2 * end_margin;
usable_w = L_base - 2 * end_margin;      // width every row may span

// Actual pitch. By default a row with fewer or smaller sockets would just be
// centred inside L, leaving dead space at both ends (a row of six 18.8mm holes
// packed at 21.8mm pitch is only 128mm wide inside a 178mm rack). So derive the
// pitch from the space available instead, and every row fills the rack end to
// end. Set spread_rows = false for the old tight-packing behaviour.
//
// A single-socket row cannot be stretched (no gap to grow), so it keeps its
// natural pitch and is simply centred.
function pitch(i) = !spread_rows || row_count(i) < 2 ? pitch_natural(i)
    : (usable_w - (row_holes(i)[0] + row_holes(i)[row_count(i) - 1]) / 2)
      / (row_count(i) - 1);

function row_width_base(i) = row_count(i) == 0 ? 0
    : row_count(i) == 1 ? row_holes(i)[0]
    : (row_count(i) - 1) * pitch(i)
      + (row_holes(i)[0] + row_holes(i)[row_count(i) - 1]) / 2;

// --- split into printable tiles --------------------------------------------
// A seam inserts `joint_len` of solid (the dovetail rib) into a gap between two
// sockets, and the tiles are then cut at that seam. For the rib to exist, and for
// no socket to be bisected, the seam must fall in a gap of EVERY row.
//
// Rows have different pitches, so their gaps do not line up. Choosing each row's
// seam independently gives every row a *different* cut x, and each tile comes out
// as a step rather than a rectangle. Instead the legal seams are the x positions
// that lie in a gap of all rows at once, and all rows share those seams — so every
// tile is a clean rectangle and the joint is a single plane. (Trade-off: because
// shared gaps are rare, this can force a lopsided split. That is deliberate; the
// alternative silently produces stepped, non-interchangeable tiles.)
max_row_width_base = max([for (i = [0 : rows - 1]) row_width_base(i)]);

active_rows   = [for (i = [0 : rows - 1]) if (row_count(i) > 0) i];
min_row_count = min([for (i = active_rows) row_count(i)]);

function base_start_x(i) = (L_base - row_width_base(i)) / 2;
function base_hole_x(i, k) = base_start_x(i) + row_holes(i)[0] / 2 + k * pitch(i);
function base_gap_x(i, k) =
    (base_hole_x(i, k)     + row_holes(i)[k]     / 2
   + base_hole_x(i, k + 1) - row_holes(i)[k + 1] / 2) / 2;

// the open span of solid between socket k and socket k+1 in row i
function gap_lo(i, k) = base_hole_x(i, k)     + row_holes(i)[k]     / 2;
function gap_hi(i, k) = base_hole_x(i, k + 1) - row_holes(i)[k + 1] / 2;

// is x strictly inside some gap of row i?
function in_gap(i, x, k) =
    k > row_count(i) - 2      ? false
  : (x > gap_lo(i, k) && x < gap_hi(i, k)) ? true
  : in_gap(i, x, k + 1);

function seam_legal(x) = [for (i = active_rows) in_gap(i, x, 0)] == [for (i = active_rows) true];

// every gap centre of every row, keeping those that are a gap in all rows
cands = [for (i = active_rows) for (k = [0 : row_count(i) - 2])
            if (seam_legal(base_gap_x(i, k))) base_gap_x(i, k)];

// how many legal seams lie strictly right of x
function count_right(x) = len([for (c = cands) if (c > x) c]);

// Index of the legal seam closest to tgt among those strictly right of prev_x that
// still leave `need_more` legal seams beyond them; -1 if there is none. Scanning
// the whole list each time avoids needing a sort (OpenSCAD 2021.01 has no sort(),
// and concat cannot be used recursively).
function best_seam(tgt, prev_x, need_more, i, best_i, best_d) =
    i >= len(cands) ? best_i
  : (cands[i] <= prev_x || count_right(cands[i]) < need_more
      ? best_seam(tgt, prev_x, need_more, i + 1, best_i, best_d)
      : let (d = abs(cands[i] - tgt))
        (d < best_d) ? best_seam(tgt, prev_x, need_more, i + 1, i, d)
                     : best_seam(tgt, prev_x, need_more, i + 1, best_i, best_d));

// the m-th shared seam (0-based) of an n-tile split: the legal seam nearest the
// evenly spaced target, still leaving one seam per remaining cut.
function pick_cut(n, m, prev_x) =
    best_seam(L_base * (m + 1) / n, prev_x, n - 2 - m, 0, -1, 1e9);

function cuts_rec(n, m, prev_x, acc) =
    m > n - 2 ? acc
    : let (k = pick_cut(n, m, prev_x))
        (k < 0) ? acc
                : cuts_rec(n, m + 1, cands[k], concat(acc, [cands[k]]));
function cuts_n(n) = cuts_rec(n, 0, -1e9, []);

// x of tile boundary g (0..n), shared by every row. The block spans the full
// [0, L] (row holes are centred inside it), so the outer boundaries are the block
// ends, not the hole start.
function bound_n(n, g) =
    (g <= 0) ? 0
  : (g >= n) ? L_base + (n - 1) * joint_len
  : cuts_n(n)[g - 1] + (g - 1) * joint_len + joint_len / 2;

function tile_width_n(n, g) = bound_n(n, g) - bound_n(n, g - 1);

// A split needs n-1 shared seams, and each row needs at least n sockets to have
// that many gaps.
max_splits = min(min_row_count, len(cands) + 1);
function tiles_ok(n) = max([for (g = [1 : n]) tile_width_n(n, g)]) <= max_tile;
function choose_tiles(n) =
    (max_tile <= 0) ? 1
    : (n >= max_splits) ? n
    : tiles_ok(n) ? n : choose_tiles(n + 1);

n_tiles  = max(1, choose_tiles(1));
n_joints = n_tiles - 1;

assert(tile == 0 || tile == -1 || (tile >= 1 && tile <= n_tiles),
       str("tile must be 0, -1, or 1..", n_tiles));
if (max_tile > 0 && max([for (g = [1 : n_tiles]) tile_width_n(n_tiles, g)]) > max_tile)
    echo(str("WARNING: widest tile still exceeds max_tile=", max_tile,
             " (only ", len(cands), " gap(s) are shared by every row; the",
             " shortest row has ", min_row_count, " socket(s))"));

function bound(g) = bound_n(n_tiles, g);
// how many shared seams fall left of socket k in row i, i.e. how many ribs the
// sockets from k onward are shifted right by
// The n_joints == 0 guard is load-bearing: OpenSCAD 2021.01 treats the reversed
// range [1:0] as [1,0] rather than empty, so seam_x(0) == 0 would match every
// hole and shift the whole rack right by joint_len.
function joints_before(i, k) =
    n_joints < 1 ? 0
                 : len([for (j = [1 : n_joints]) if (seam_x(j) < base_hole_x(i, k)) j]);

function row_width(i) = row_count(i) == 0 ? 0 : row_width_base(i) + n_joints * joint_len;
max_row_width = max([for (i = [0 : rows - 1]) row_width(i)]);
L = max_row_width + 2 * end_margin;

function row_start_x(i) = (L - row_width(i)) / 2;
function hole_x(i, k) = base_hole_x(i, k) + joints_before(i, k) * joint_len;

// seam j is the boundary between tile j and tile j+1; it sits in the rib that was
// inserted at that shared seam, so it is the same x for every row.
function seam_x(j) = bound(j);

// --- slanted inter-row wall -------------------------------------------------
// Line through row 1's (front row's) two end-hole back edges.
// back edge of a front-aligned hole = front_margin + hole diameter.
wall_x_left = hole_x(0, 0);
wall_be_left = front_margin + row_holes(0)[0];
wall_x_right = hole_x(0, row_count(0) - 1);
wall_be_right = front_margin + row_holes(0)[row_count(0) - 1];
wall_b = row_count(0) < 2 ? 0
    : (wall_be_right - wall_be_left) / (wall_x_right - wall_x_left);
function wall_line(x) = wall_be_left + wall_b * (x - wall_x_left);
// Shift the line back so every row-1 hole clears by back_margin.
function wall_req(k) =
    front_margin + row_holes(0)[k] + back_margin - wall_line(hole_x(0, k));
wall_shift = max([for (k = [0 : row_count(0) - 1]) wall_req(k)]);
function wall_y(x) = wall_line(x) + wall_shift;

// --- row 2 depth (rear-aligned, its front-most hole starts at the strip crest)
wall_span = sqrt(1 + wall_b * wall_b);
function crest_y(x) = wall_y(x) + front_margin * wall_span;
// With a single row there is no back row to set the depth, so derive it from
// row 1's own extent: its strip, its widest hole, then the rear margin.
D = row_count(1) > 0
    ? max([for (k = [0 : row_count(1) - 1])
               crest_y(hole_x(1, k)) + row_holes(1)[k]]) + back_margin
    : front_margin + row_max_hole(0) + back_margin;

function tier_top(i) = first_row_height + i * row_step;
top_max = tier_top(rows - 1);

// --- hole centre lines ------------------------------------------------------
// row 1 front-aligned, row 2 rear-aligned
function hole_y(i, k) = i == 0
    ? front_margin + row_holes(i)[k] / 2
    : D - back_margin - row_holes(i)[k] / 2;

// The label strip is flat in Z (the rack has no ramp), so label placement is a
// plain translate. Row 2's strip is slanted in PLAN only (it follows wall_y), so
// its depth is measured perpendicular to the wall.
pH = [-wall_b / wall_span, 1 / wall_span, 0];          // perp to wall, pointing back

// label centre for row i, socket k: half a front_margin behind the row's front
// edge (row 0's front edge is y=0, row 2's is wall_y).
function label_y(i, k) = i == 0
    ? front_margin / 2
    : wall_y(hole_x(1, k)) + (front_margin / 2) * pH[1];

BIG = 2 * (L + D + top_max) + 10;   // bounding size for tile-region clipping

// The riser slope is derived from row 1's two END holes, so an explicit layout
// can make it far steeper than the near-flat default. Warn when it gets big
// enough to visibly skew the back row or eat the usable depth.
if (explicit_layout && abs(wall_b) > 0.15) {
    wall_steep = abs(wall_b) > 0.4 ? "much steeper" : "steeper";
    wall_end_a = rack_data[row_index(0, 0)][1];
    wall_end_b = rack_data[row_index(0, row_count(0) - 1)][1];
    echo(str("WARNING: wall_b=", wall_b, " is ", wall_steep,
             " than the ~0.04 an automatic layout gives. It is set by the two ",
             "end sockets of row 1 (", wall_end_a, " and ", wall_end_b,
             "); put a small socket at each end to flatten it, or accept a ",
             "visibly skewed back row."));
}

echo(str("rack: ", n, " cylinders / ", rows, " rows (",
         [for (i = [0 : rows - 1]) row_count(i)], "), layout=", layout_mode,
         ", split=", split,
         ", L=", L, " x depth=", D, ", row widths=",
         [for (i = [0 : rows - 1]) row_width(i)],
         ", wall_b=", wall_b, ", wall(0)=", wall_y(0), ", wall(L)=",
         wall_y(L), ", tallest tier=", top_max, ", chamfer=", chamfer,
         ", units=", units));
echo(str("split: ", n_tiles, " tile(s), ", n_joints, " seam(s), joint_len=", joint_len,
         ", max_tile=", max_tile, ", L_base=", L_base, ", L=", L));

// ---------------------------------------------------------------------------
// Row 1's back edge is the slanted wall line, because with two rows that line
// is the SHARED boundary with row 2. With a single row there is nothing to
// share it with, so the back goes straight back to D -- otherwise the rack
// comes out as a wedge tapering along its length.
module row0_pts_mod() {
    if (row_count(1) > 0)
        polygon([[0, 0], [L, 0], [L, wall_y(L)], [0, wall_y(0)]]);
    else
        polygon([[0, 0], [L, 0], [L, D], [0, D]]);
}
module row1_pts_mod() {
    polygon([[0, wall_y(0)], [L, wall_y(L)], [L, D], [0, D]]);
}

// Rows are flat-topped: the front strip is level with the tier top, so there is
// no ramp plane to subtract. The chamfer in chamfered_block() bevels the tier
// edges (including the strip's outer edge) as it does every other convex edge.
module rack_block() {
    union() {
        if (row_count(0) > 0) linear_extrude(height = tier_top(0)) row0_pts_mod();
        if (row_count(1) > 0) linear_extrude(height = tier_top(1)) row1_pts_mod();
    }
}

module rack_holes() {
    for (i = [0 : rows - 1])
        if (row_count(i) > 0)
            for (k = [0 : row_count(i) - 1])
                translate([hole_x(i, k), hole_y(i, k), floor_thickness])
                    // +1 overshoot avoids a coplanar top face in the difference
                    cylinder(h = tier_top(i) - floor_thickness + 1,
                             d = row_holes(i)[k]);
}

// Labels stand PROUD of the flat strip: each glyph is extruded along +Z from
// -label_sink (a hair inside the base, so the two colour groups bond instead of
// sharing a coplanar face) up to label_rise.
module rack_labels_solid() {
    for (i = [0 : rows - 1])
        if (row_count(i) > 0)
            for (k = [0 : row_count(i) - 1]) {
                lbl = rack_data[row_index(i, k)][1];
                if (len(lbl) > 0)
                    translate([hole_x(i, k), label_y(i, k),
                               tier_top(i) - label_sink])
                        linear_extrude(height = label_sink + label_rise)
                            text(lbl, size = label_size,
                                 halign = "center", valign = "center");
            }
}

// ---------------------------------------------------------------------------
// Chamfer: 45 deg bevel on every convex edge except the base perimeter.
// Morphological opening (two Minkowski sums with an octahedron kernel) of the
// block first extended straight down, so the base perimeter is never an edge;
// holes/labels are cut afterwards, so their rims stay sharp.

cr = chamfer;
cm = max(2 * chamfer, 5);
cext = chamfer + 1;

module octa(r) {
    polyhedron(
        points = [[r,0,0],[-r,0,0],[0,r,0],[0,-r,0],[0,0,r],[0,0,-r]],
        faces = [[0,2,4],[2,1,4],[1,3,4],[3,0,4],
                 [2,0,5],[1,2,5],[3,1,5],[0,3,5]],
        convexity = 10);
}

module body_extended() {
    union() {
        rack_block();
        translate([0, 0, -cext]) cube([L, D, cext]);
    }
}

module bigbox() {
    translate([-cm, -cm, -(cext + cm)])
        cube([L + 2 * cm, D + 2 * cm, top_max + cext + 2 * cm]);
}

module chamfered_block() {
    if (chamfer <= 0) {
        rack_block();
    } else {
        intersection() {
            minkowski() {
                difference() {
                    bigbox();
                    minkowski() {
                        difference() { bigbox(); body_extended(); }
                        octa(cr);
                    }
                }
                octa(cr);
            }
            translate([-cm, -cm, 0])
                cube([L + 2 * cm, D + 2 * cm, top_max + cm + 1]);
        }
    }
}

// ---------------------------------------------------------------------------
// Split into printable tiles with vertical sliding dovetails.
//
// Each seam inserts `joint_len` of solid between two adjacent sockets (see the
// layout section). That rib is a full-height, hole-free block, so a dovetail
// cutter can run all the way through in Z: tiles slide together vertically and
// the joint resists lengthwise pull. Because every row shares the same seam x,
// the joint is a single plane across the whole rack; the dovetail is still built
// per row (they sit at different depths) but all at that one x.

dt_depth   = max(from_mm(2), joint_len / 2 - from_mm(1));  // tenon reach into the neighbour
dt_overlap = from_mm(0.6);                         // neck sunk into the tile so the union fuses

function row_y_lo(i, x) = (i == 0) ? 0 : wall_y(x);
function row_y_hi(i, x) = (i == 0) ? wall_y(x) : D;
function seam_cy(i, j)     = let (x = seam_x(j)) (row_y_lo(i, x) + row_y_hi(i, x)) / 2;
function seam_half_w(i, j) = let (x = seam_x(j))
    min((row_y_hi(i, x) - row_y_lo(i, x)) / 2 - from_mm(1.5), from_mm(7));
function seam_half_n(i, j) = max(from_mm(1), seam_half_w(i, j) - dt_depth * tan(dovetail_angle));

// Trapezoid in XY (neck at the seam x, widening into the neighbour), extruded
// through the full tier height. `grow` inflates it for the female groove. The
// neck is carried a little way into the lower tile (side x-dt_overlap..xc) so
// the male prism actually fuses with the body instead of just touching a face.
// `z_extra` lets the (subtracted) groove overshoot the tier top while the
// (added) tenon stays flush.
module dovetail_prism(i, j, grow, z_extra) {
    xc = seam_x(j);
    yc = seam_cy(i, j);
    hw = seam_half_w(i, j) + grow;
    hn = seam_half_n(i, j) + grow;
    t  = dt_depth + grow;
    linear_extrude(height = tier_top(i) + z_extra)
        polygon([[xc - dt_overlap, yc - hn], [xc, yc - hn],
                 [xc + t, yc - hw], [xc + t, yc + hw],
                 [xc, yc + hn], [xc - dt_overlap, yc + hn]]);
}

function bound_l(g) = bound(g - 1);
function bound_r(g) = bound(g);
function tile_width(g)  = bound_r(g) - bound_l(g);
function tile_min_x(g)  = bound_l(g);
function tile_offset(g) = (g <= 1) ? 0 : tile_offset(g - 1) + tile_width(g - 1) + tile_gap;

module row_plan(i) { if (i == 0) row0_pts_mod(); else row1_pts_mod(); }

// The solid plan for tile g: both rows clipped to the *same* seam-to-seam span, so
// a tile is a clean rectangle rather than a step. The outer ends are left open (the
// block already ends there).
//
// Clip in **x only**, and let each row's own polygon define its y extent. Clipping
// row 0 to a constant `y = wall_y(x)` is wrong: `wall_y` is a *sloped* line, so a
// constant taken at the tile's right edge truncates row 0 along its whole length
// and opens a gap to row 1 — which silently splits each tile into two solids (the
// per-triangle checks still pass, because each piece is individually closed). The
// row polygons already meet exactly along `wall_y(x)` and span the full depth
// together, so intersecting with an x-only band leaves a plain rectangle with the
// sloped seam edge intact.
//
// OpenSCAD 2021.01 note: `linear_extrude` must wrap a *single* 2D child. Extruding
// a `for` loop or a `union()` of several 2D shapes yields
// `ERROR: The given mesh is not closed!` (16 facets, no solid), so the rows are
// unioned in 2D first and extruded once.
module tile_region(g) {
    eps = from_mm(0.001);
    xl = (g <= 1) ? -BIG : bound_l(g);
    xr = (g >= n_tiles) ? BIG : bound_r(g);
    linear_extrude(height = top_max + 1)
        union() {
            for (i = active_rows)
                intersection() {
                    row_plan(i);
                    translate([xl - eps, -BIG])
                        square([xr - xl + 2 * eps, D + 2 * BIG]);
                }
        }
}

// One printable tile: chamfered body clipped to the tile region, with male
// tenons added and female grooves cut at the seams it owns. Male/female split
// follows tile order (tenon on the lower-x tile).
module tile_solid(g) {
    difference() {
        union() {
            intersection() { chamfered_block(); tile_region(g); }
            for (j = [1 : n_joints]) if (g == j)
                for (i = active_rows) dovetail_prism(i, j, 0, 0);           // tenon
        }
        rack_holes();
        for (j = [1 : n_joints]) if (g == j + 1)
            for (i = active_rows) dovetail_prism(i, j, joint_clearance, from_mm(1)); // groove
    }
}

// All tiles laid out left-to-right with `tile_gap` between them (fits no bed
// as a whole, but useful for one preview/export of every part).
module all_tiles() {
    for (g = [1 : n_tiles])
        translate([tile_offset(g) - tile_min_x(g), 0, 0]) tile_solid(g);
}

module all_tiles_labels() {
    for (g = [1 : n_tiles])
        translate([tile_offset(g) - tile_min_x(g), 0, 0])
            intersection() { rack_labels_solid(); tile_region(g); }
}

// The bare base, with NO labels. This is what part="base" exports, and what the
// two-colour 3MF pairs with part="labels" — the label geometry must appear in
// exactly one of the two meshes or it renders twice.
module base_object() {
    if (tile == 0)
        difference() { chamfered_block(); rack_holes(); }
    else if (tile == -1)
        all_tiles();
    else
        tile_solid(tile);
}

module labels_object() {
    if (tile == 0)
        rack_labels_solid();
    else if (tile == -1)
        all_tiles_labels();
    else
        intersection() { rack_labels_solid(); tile_region(tile); }
}

// ---------------------------------------------------------------------------
scale(U)
union() {
    if (part == "all") union() { base_object(); labels_object(); }
    if (part == "base") base_object();
    if (part == "labels") labels_object();
    if (part == "colored") {
        // two-colour PNG preview only: color() is ignored on mesh export
        color(base_color) base_object();
        color(label_color) labels_object();
    }
    if (part == "info") cube(1);          // fast metadata query (see tools/build.py)
}
