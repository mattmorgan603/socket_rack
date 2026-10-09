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
//     same distance (ramp_depth) from the row's front edge
//   - row 2 (back) holes are REAR-aligned: every hole's rear edge sits at the same
//     distance (back_margin) from the row's rear edge
//   - each row uses one even pitch = row_max_hole + gap (its largest hole sets the
//     spacing for the whole row), so a row's width = (count-1)*pitch + half of
//     each end hole
//   - the riser between the two tier tops is SLANTED in plan: its line is parallel
//     to the line through row 1's two end-hole back edges, shifted back so every
//     row-1 hole clears it by back_margin
//   - a ramp (ramp_depth deep / ramp_rise high) runs along each row's front edge;
//     row 2's ramp follows the slanted wall
//   - labels are ENGRAVED (recessed) into the ramps - single colour
//   - serpentine placement: row 1 fills right-to-left, row 2 left-to-right, so
//     both ramps taper the same way and each row's smallest hole is on its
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
clearance = from_mm(0.4);        // added to every hole diameter (0 = exact fit)
end_margin = gap;                // solid material left/right of the longest row
floor_thickness = from_mm(4);    // constant material below every hole
back_margin = from_mm(3);        // material behind row-1 holes / ahead of row-2 rear

/* [Ramps + labels] */
ramp_depth = from_mm(8);         // plan depth of the front ramp strip (label strip)
ramp_rise = from_mm(3);          // how far the ramp drops over ramp_depth (~21 deg)
label_size = from_mm(4);         // font size of the engraved labels
engrave_depth = from_mm(0.6);    // how deep labels are recessed into the ramp

/* [Chamfer] */
chamfer = from_mm(0.8);          // 45 deg bevel on convex edges (0 = off)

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
function sorted_asc(i) = i >= n - 1 ? true
    : rack_data[i][0] <= rack_data[i + 1][0] && sorted_asc(i + 1);
assert(sorted_asc(0),
       "cylinders.scad is not sorted smallest-to-largest - regenerate the data.");
assert(rows == 1 || rows == 2, "rows must be 1 or 2");
assert(gap >= 0, "gap must be >= 0");
assert(clearance >= 0, "clearance must be >= 0");
assert(back_margin >= 0, "back_margin must be >= 0");
assert(ramp_depth > 0, "ramp_depth must be > 0");
assert(ramp_rise >= 0, "ramp_rise must be >= 0");
assert(ramp_rise < ramp_depth, "ramp_rise must be < ramp_depth");
assert(ramp_depth >= label_size,
       str("ramp_depth (", ramp_depth, ") must be >= label_size (", label_size,
           ") so labels fit on the ramp"));
assert(engrave_depth > 0 && engrave_depth < ramp_rise,
       "engrave_depth must be in (0, ramp_rise)");
assert(chamfer >= 0, "chamfer must be >= 0");
assert(row_step > ramp_rise,
       "row_step must exceed ramp_rise so the riser survives the row-2 ramp");
assert(first_row_height > ramp_rise + floor_thickness,
       str("first_row_height (", first_row_height, ") must exceed ramp_rise + ",
           "floor_thickness (", ramp_rise + floor_thickness, ")"));
assert(rows == 1 || n >= 2,
       "a 2-row rack needs at least 2 cylinders");

function hole_d(j) = rack_data[j][0] + clearance;

// --- split: contiguous, minimises max(row width) ----------------------------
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
split = (rows == 1 || n <= 1) ? n : best_split(1, 1, split_cost(1));

function row_lo(i) = i == 0 ? 0 : split;
function row_hi(i) = i == 0 ? split - 1 : n - 1;
function row_count(i) = max(0, row_hi(i) - row_lo(i) + 1);

// serpentine: even rows (front = 0) fill right-to-left, odd rows left-to-right.
// k is the left-to-right slot; maps to a global data index.
function row_index(i, k) = (i % 2 == 0) ? row_hi(i) - k : row_lo(i) + k;
function row_holes(i) = [for (k = [0 : row_count(i) - 1]) hole_d(row_index(i, k))];
function row_max_hole(i) = row_count(i) == 0 ? 0 : max(row_holes(i));
function pitch(i) = row_max_hole(i) + gap;
function row_width_base(i) = row_count(i) == 0 ? 0
    : (row_count(i) - 1) * pitch(i)
      + (row_holes(i)[0] + row_holes(i)[row_count(i) - 1]) / 2;

// --- split into printable tiles --------------------------------------------
// Every hole in a row sits on one even pitch, so equal *counts* are not equal
// *widths* (a 4/3 split of a 7-socket row is badly lopsided). Instead the seams
// are chosen to balance width: for a candidate tile count n, place the n-1 cuts
// near evenly spaced target x positions snapped to the nearest legal gap between
// two sockets, and keep the smallest n whose widest tile still fits `max_tile`.
// A seam inserts `joint_len` of solid (the dovetail rib) into that gap. Every
// row gains the same number of ribs, so tile boundaries stay comparable and the
// row centring is unchanged from the base layout.
max_row_width_base = max([for (i = [0 : rows - 1]) row_width_base(i)]);
L_base = max_row_width_base + 2 * end_margin;

active_rows   = [for (i = [0 : rows - 1]) if (row_count(i) > 0) i];
min_row_count = min([for (i = active_rows) row_count(i)]);

function base_start_x(i) = (L_base - row_width_base(i)) / 2;
function base_hole_x(i, k) = base_start_x(i) + row_holes(i)[0] / 2 + k * pitch(i);
function base_gap_x(i, k) =
    (base_hole_x(i, k)     + row_holes(i)[k]     / 2
   + base_hole_x(i, k + 1) - row_holes(i)[k + 1] / 2) / 2;

// nearest gap x to a target, searched over [lo, hi]
function pick_gap(i, tgt, k, hi, best_k, best_d) =
    k > hi ? best_k
    : let (d = abs(base_gap_x(i, k) - tgt))
      (d < best_d) ? pick_gap(i, tgt, k + 1, hi, k, d)
                   : pick_gap(i, tgt, k + 1, hi, best_k, best_d);

// the m-th cut (0-based) of an n-tile row, given the previous cut's slot index
function pick_cut(i, n, m, prev) =
    let (lo = prev + 1,
         hi = row_count(i) - n + m,          // leave one gap per remaining cut
         tgt = base_start_x(i) + (m + 1) * row_width_base(i) / n)
        pick_gap(i, tgt, lo, hi, lo, abs(base_gap_x(i, lo) - tgt));

function cuts_rec(i, n, m, prev, acc) =
    m > n - 2 ? acc
    : let (c = pick_cut(i, n, m, prev)) cuts_rec(i, n, m + 1, c, concat(acc, [c]));
function cuts_n(i, n) = cuts_rec(i, n, 0, -1, []);

// x of tile boundary g (0..n) for row i in an n-tile split. The block spans the
// full [0, L] for both rows (row holes are centred inside it), so the outer
// boundaries are the block ends, not the hole start.
function bound_n(i, n, g) =
    (g <= 0) ? 0
  : (g >= n) ? L_base + (n - 1) * joint_len
  : let (c = cuts_n(i, n)[g - 1])
    base_gap_x(i, c) + (g - 1) * joint_len + joint_len / 2;

function tile_width_n(n, g) =
    max([for (i = active_rows) bound_n(i, n, g) - bound_n(i, n, g - 1)]);
function tiles_ok(n) = max([for (g = [1 : n]) tile_width_n(n, g)]) <= max_tile;
function choose_tiles(n) =
    (max_tile <= 0) ? 1
    : (n >= min_row_count) ? n
    : tiles_ok(n) ? n : choose_tiles(n + 1);

n_tiles  = max(1, choose_tiles(1));
n_joints = n_tiles - 1;

assert(tile == 0 || tile == -1 || (tile >= 1 && tile <= n_tiles),
       str("tile must be 0, -1, or 1..", n_tiles));
if (max_tile > 0 && max([for (g = [1 : n_tiles]) tile_width_n(n_tiles, g)]) > max_tile)
    echo(str("WARNING: widest tile still exceeds max_tile=", max_tile,
             " (a row has only ", min_row_count, " socket(s) to split)"));

function cuts(i) = cuts_n(i, n_tiles);
function bound(i, g) = bound_n(i, n_tiles, g);
function joints_before(i, k) = len([for (c = cuts(i)) if (c < k) c]);

function row_width(i) = row_count(i) == 0 ? 0 : row_width_base(i) + n_joints * joint_len;
max_row_width = max([for (i = [0 : rows - 1]) row_width(i)]);
L = max_row_width + 2 * end_margin;

function row_start_x(i) = (L - row_width(i)) / 2;
function hole_x(i, k) = base_hole_x(i, k) + joints_before(i, k) * joint_len;

// seam j is the boundary between tile j and tile j+1; it sits in the rib that
// was inserted between the two sockets straddling it (slots k_left, k_right)
function k_left(i, j)  = cuts(i)[j - 1];
function k_right(i, j) = k_left(i, j) + 1;
function seam_x(i, j)  = bound(i, j);

// --- slanted inter-row wall -------------------------------------------------
// Line through row 1's (front row's) two end-hole back edges.
// back edge of a front-aligned hole = ramp_depth + hole diameter.
wall_x_left = hole_x(0, 0);
wall_be_left = ramp_depth + row_holes(0)[0];
wall_x_right = hole_x(0, row_count(0) - 1);
wall_be_right = ramp_depth + row_holes(0)[row_count(0) - 1];
wall_b = row_count(0) < 2 ? 0
    : (wall_be_right - wall_be_left) / (wall_x_right - wall_x_left);
function wall_line(x) = wall_be_left + wall_b * (x - wall_x_left);
// Shift the line back so every row-1 hole clears by back_margin.
function wall_req(k) =
    ramp_depth + row_holes(0)[k] + back_margin - wall_line(hole_x(0, k));
wall_shift = max([for (k = [0 : row_count(0) - 1]) wall_req(k)]);
function wall_y(x) = wall_line(x) + wall_shift;

// --- row 2 depth (rear-aligned, its front-most hole starts at the ramp crest)
wall_span = sqrt(1 + wall_b * wall_b);
function crest_y(x) = wall_y(x) + ramp_depth * wall_span;
D = max([for (k = [0 : row_count(1) - 1])
             crest_y(hole_x(1, k)) + row_holes(1)[k]]) + back_margin;

function tier_top(i) = first_row_height + i * row_step;
top_max = tier_top(rows - 1);

// --- hole centre lines ------------------------------------------------------
// row 1 front-aligned, row 2 rear-aligned
function hole_y(i, k) = i == 0
    ? ramp_depth + row_holes(i)[k] / 2
    : D - back_margin - row_holes(i)[k] / 2;

// --- ramp / label frame -----------------------------------------------------
theta = atan2(ramp_rise, ramp_depth);
cos_t = cos(theta);
sin_t = sin(theta);
e1 = [1 / wall_span, wall_b / wall_span, 0];           // along the wall (plan)
pH = [-wall_b / wall_span, 1 / wall_span, 0];          // perp to wall, pointing back
nN = [sin_t * wall_b / wall_span, -sin_t / wall_span, cos_t];   // ramp normal
e2 = [-cos_t * wall_b / wall_span, cos_t / wall_span, sin_t];   // up the ramp
function ramp_frame(p) = [
    [e1[0], e2[0], nN[0], p[0]],
    [e1[1], e2[1], nN[1], p[1]],
    [e1[2], e2[2], nN[2], p[2]],
    [0, 0, 0, 1]];
// point on row-2's ramp at perpendicular depth ramp_depth/2 behind the wall
function ramp_mid(x) = [
    x + (ramp_depth / 2) * pH[0],
    wall_y(x) + (ramp_depth / 2) * pH[1],
    tier_top(1) - ramp_rise + (ramp_depth / 2) * tan(theta)];

BIG = 2 * (L + D + top_max) + 10;   // bounding size for ramp cut cubes

echo(str("rack: ", n, " cylinders / ", rows, " rows (",
         [for (i = [0 : rows - 1]) row_count(i)], "), split=", split,
         ", L=", L, " x depth=", D, ", row widths=",
         [for (i = [0 : rows - 1]) row_width(i)],
         ", wall_b=", wall_b, ", wall(0)=", wall_y(0), ", wall(L)=",
         wall_y(L), ", tallest tier=", top_max, ", chamfer=", chamfer,
         ", units=", units));
echo(str("split: ", n_tiles, " tile(s), ", n_joints, " seam(s), joint_len=", joint_len,
         ", max_tile=", max_tile, ", L_base=", L_base, ", L=", L));

// ---------------------------------------------------------------------------
module row0_pts_mod() { polygon([[0, 0], [L, 0], [L, wall_y(L)], [0, wall_y(0)]]); }
module row1_pts_mod() {
    polygon([[0, wall_y(0)], [L, wall_y(L)], [L, D], [0, D]]);
}

// subtract only the material of a tier that sits above its ramp plane
module ramp_cut_row0() {
    translate([0, 0, tier_top(0) - ramp_rise])
        rotate([theta, 0, 0])
            translate([-BIG, -BIG, 0])
                cube([2 * BIG, 2 * BIG, BIG]);
}
module ramp_cut_row1() {
    multmatrix(ramp_frame([0, wall_y(0), tier_top(1) - ramp_rise]))
        translate([-BIG, -BIG, 0])
            cube([2 * BIG, 2 * BIG, BIG]);
}

module rack_block() {
    union() {
        if (row_count(0) > 0)
            difference() {
                linear_extrude(height = tier_top(0)) row0_pts_mod();
                intersection() {
                    linear_extrude(height = top_max + 1) row0_pts_mod();
                    ramp_cut_row0();
                }
            }
        if (row_count(1) > 0)
            difference() {
                linear_extrude(height = tier_top(1)) row1_pts_mod();
                intersection() {
                    linear_extrude(height = top_max + 1) row1_pts_mod();
                    ramp_cut_row1();
                }
            }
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

// labels are recessed into the ramps (subtract these solids)
// rack_labels_cut() subtracts overshooting solids to engrave the recesses;
// rack_labels_inlay() emits positive solids filling the recess exactly (flush).
// Both share one placement routine; only the extrude height differs.
module rack_labels(extrude_h) {
    if (row_count(0) > 0)
        for (k = [0 : row_count(0) - 1]) {
            lbl = rack_data[row_index(0, k)][1];
            if (len(lbl) > 0)
                translate([hole_x(0, k), ramp_depth / 2,
                           tier_top(0) - ramp_rise / 2])
                    rotate([theta, 0, 0])
                        translate([0, 0, -engrave_depth])
                            linear_extrude(height = extrude_h)
                                text(lbl, size = label_size,
                                     halign = "center", valign = "center");
        }
    if (row_count(1) > 0)
        for (k = [0 : row_count(1) - 1]) {
            lbl = rack_data[row_index(1, k)][1];
            if (len(lbl) > 0)
                multmatrix(ramp_frame(ramp_mid(hole_x(1, k))))
                    translate([0, 0, -engrave_depth])
                        linear_extrude(height = extrude_h)
                            text(lbl, size = label_size,
                                 halign = "center", valign = "center");
        }
}

module rack_labels_cut() {
    // overshoots the ramp surface by 0.2 so the difference is clean
    rack_labels(engrave_depth + 0.2);
}

module rack_labels_inlay() {
    // spans exactly [-engrave_depth, 0] along the ramp normal -> flush
    rack_labels(engrave_depth);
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
// the joint resists lengthwise pull. Row 0 and row 1 are independent, so a seam
// is where each row's own rib happens to fall (the seam x differs per row).

dt_depth   = max(from_mm(2), joint_len / 2 - from_mm(1));  // tenon reach into the neighbour
dt_overlap = from_mm(0.6);                         // neck sunk into the tile so the union fuses

function row_y_lo(i, x) = (i == 0) ? 0 : wall_y(x);
function row_y_hi(i, x) = (i == 0) ? wall_y(x) : D;
function seam_cy(i, j)     = let (x = seam_x(i, j)) (row_y_lo(i, x) + row_y_hi(i, x)) / 2;
function seam_half_w(i, j) = let (x = seam_x(i, j))
    min((row_y_hi(i, x) - row_y_lo(i, x)) / 2 - from_mm(1.5), from_mm(7));
function seam_half_n(i, j) = max(from_mm(1), seam_half_w(i, j) - dt_depth * tan(dovetail_angle));

// Trapezoid in XY (neck at the seam x, widening into the neighbour), extruded
// through the full tier height. `grow` inflates it for the female groove. The
// neck is carried a little way into the lower tile (side x-dt_overlap..xc) so
// the male prism actually fuses with the body instead of just touching a face.
// `z_extra` lets the (subtracted) groove overshoot the tier top while the
// (added) tenon stays flush.
module dovetail_prism(i, j, grow, z_extra) {
    xc = seam_x(i, j);
    yc = seam_cy(i, j);
    hw = seam_half_w(i, j) + grow;
    hn = seam_half_n(i, j) + grow;
    t  = dt_depth + grow;
    linear_extrude(height = tier_top(i) + z_extra)
        polygon([[xc - dt_overlap, yc - hn], [xc, yc - hn],
                 [xc + t, yc - hw], [xc + t, yc + hw],
                 [xc, yc + hn], [xc - dt_overlap, yc + hn]]);
}

function bound_l(i, g) = bound(i, g - 1);
function bound_r(i, g) = bound(i, g);
function tile_width(g)  = max([for (i = active_rows) bound_r(i, g) - bound_l(i, g)]);
function tile_min_x(g)  = min([for (i = active_rows) bound_l(i, g)]);
function tile_offset(g) = (g <= 1) ? 0 : tile_offset(g - 1) + tile_width(g - 1) + tile_gap;

module row_plan(i) { if (i == 0) row0_pts_mod(); else row1_pts_mod(); }

// Everything of the plan that belongs to tile g (each row clipped to its own
// seam-to-seam span, so the two rows can be cut at different x). The outer ends
// are left open (the block already ends there).
//
// Two OpenSCAD 2021.01 constraints shape this, both learned the hard way:
//   * `linear_extrude` must wrap a *single* 2D child. Extruding a `for` loop or a
//     `union()` of several 2D shapes yields `ERROR: The given mesh is not closed!`
//     (it renders 16 facets and no solid), so the rows are unioned in 2D first and
//     extruded once.
//   * The rows meet along `wall_y(x)`, so a plain 2D union leaves a coincident
//     shared edge that survives into the mesh as an edge used 4x (non-manifold,
//     and CGAL reports `Simple: no`). Each row is therefore extended `eps` *past*
//     the shared boundary before the union, so the union has no coincident edge.
//     The overlap is 0.002 mm — far below print resolution.
module tile_region(g) {
    eps = from_mm(0.001);
    linear_extrude(height = top_max + 1)
        union() {
            for (i = active_rows) {
                xl = (g <= 1) ? -BIG : bound_l(i, g);
                xr = (g >= n_tiles) ? BIG : bound_r(i, g);
                yl = (i == 0) ? -BIG : wall_y(xl) - eps;
                yr = (i == 0) ? wall_y(xr) + eps : D + BIG;
                intersection() {
                    row_plan(i);
                    translate([xl - eps, yl]) square([xr - xl + 2 * eps, yr - yl]);
                }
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
        rack_labels_cut();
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
            intersection() { rack_labels_inlay(); tile_region(g); }
}

module base_object() {
    if (tile == 0)
        difference() { chamfered_block(); rack_holes(); rack_labels_cut(); }
    else if (tile == -1)
        all_tiles();
    else
        tile_solid(tile);
}

module labels_object() {
    if (tile == 0)
        rack_labels_inlay();
    else if (tile == -1)
        all_tiles_labels();
    else
        intersection() { rack_labels_inlay(); tile_region(tile); }
}

// ---------------------------------------------------------------------------
scale(U)
union() {
    if (part == "all" || part == "base") base_object();
    if (part == "labels") labels_object();
    if (part == "colored") {
        // two-colour PNG preview only: color() is ignored on mesh export
        color(base_color) base_object();
        color(label_color) labels_object();
    }
    if (part == "info") cube(1);          // fast metadata query (see tools/build.py)
}
