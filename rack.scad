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
assert(part == "all" || part == "base" || part == "labels" || part == "colored",
       "part must be \"all\", \"base\", \"labels\", or \"colored\"");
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
function row_width(i) = row_count(i) == 0 ? 0
    : (row_count(i) - 1) * pitch(i)
      + (row_holes(i)[0] + row_holes(i)[row_count(i) - 1]) / 2;

max_row_width = max([for (i = [0 : rows - 1]) row_width(i)]);
L = max_row_width + 2 * end_margin;

function row_start_x(i) = (L - row_width(i)) / 2;
function hole_x(i, k) = row_start_x(i) + row_holes(i)[0] / 2 + k * pitch(i);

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
scale(U)
union() {
    if (part == "all" || part == "base")
        difference() {
            chamfered_block();
            rack_holes();
            rack_labels_cut();
        }
    if (part == "labels")
        rack_labels_inlay();
    if (part == "colored") {
        // two-colour PNG preview only: color() is ignored on mesh export
        color(base_color)
            difference() {
                chamfered_block();
                rack_holes();
                rack_labels_cut();
            }
        color(label_color)
            rack_labels_inlay();
    }
}
