#!/usr/bin/env python3
"""Convert a cylinders CSV into cylinders.scad (data file for rack.scad).

Usage:
    python3 tools/csv_to_scad.py craftsman_sae_impact.csv
    python3 tools/csv_to_scad.py --units inch -o cylinders.scad craftsman_sae_impact.csv
    python3 tools/csv_to_scad.py --rows 1 data.csv

CSV format (blank lines and #-comment lines are ignored):
    diameter,label
    0.885,3/8
    1.255,7/8

- diameter: float, in the unit given by --units (mm by default)
- label:    free text, may be empty; raised from the row's front strip

Optional columns give an explicit layout, for when diameter order is not the
order you want (e.g. a 9/16 socket can be wider than a 1/2 one):

    diameter,label,row,order
    0.885,3/8,1,1
    1.255,7/8,2,1

- row:   1 or 2. If ANY row is given, ALL must be, and both rows must be
         non-empty. Presence switches the model from automatic layout
         (data_layout="auto", sorted by diameter) to explicit
         (data_layout="explicit", rack.scad reads rack_rows).
- order: position within the row. Optional; rows keep CSV order when omitted.

The generated file is data only; all geometry lives in rack.scad.
Exit code is 0 even when warnings are printed (warnings never affect geometry).
"""
import argparse
import csv
import io
import sys
from pathlib import Path

MM_PER_INCH = 25.4
TEXT_WIDTH_FACTOR = 0.62   # rough glyph advance per em (fit warnings only)

# Defaults in mm, mirrored from rack.scad.
DEFAULT_GAP_MM = 3.0
DEFAULT_CLEARANCE_MM = 0.4
DEFAULT_LABEL_SIZE_MM = 4.0
DEFAULT_CHAMFER_MM = 0.8


def fail(msg: str) -> "None":
    print(f"error: {msg}", file=sys.stderr)
    sys.exit(1)


def from_mm(x: float, units: str) -> float:
    return x / MM_PER_INCH if units == "inch" else x


def parse_args(argv):
    p = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    p.add_argument("csv_file", type=Path)
    p.add_argument("-o", "--output", type=Path, default=None,
                   help="output path (default: cylinders.scad next to the CSV)")
    p.add_argument("--units", choices=["mm", "inch"], default="mm",
                   help="unit of CSV diameters; must match `units` in rack.scad")
    p.add_argument("--rows", type=int, default=2,
                   help="row count, used ONLY for label fit warnings (default: 2)")
    p.add_argument("--gap", type=float, default=None,
                   help="gap between holes, in --units (default: 3mm)")
    p.add_argument("--clearance", type=float, default=None,
                   help="hole clearance, in --units (default: 0.4mm)")
    p.add_argument("--label-size", type=float, default=None, dest="label_size",
                   help="label font size, in --units (default: 4mm)")
    p.add_argument("--front-margin", type=float, default=None,
                   dest="front_margin",
                   help="front strip depth, in --units (default: label_size + 2*chamfer)")
    p.add_argument("--chamfer", type=float, default=None,
                   help="chamfer size, in --units (default: 0.8mm); only used "
                        "to derive --front-margin")
    p.add_argument("--no-spread", action="store_true",
                   help="assume rack.scad spread_rows=false, i.e. pack each row "
                        "at its own pitch instead of spreading it")
    p.add_argument("--no-warn", action="store_true", help="skip label fit warnings")
    return p.parse_args(argv)


def read_cylinders(path: Path):
    """Return list of (diameter: float, label: str, row: int|None, order: int|None).

    `row`/`order` are None when the CSV has no such column (automatic layout).
    """
    if not path.is_file():
        fail(f"CSV file not found: {path}")
    text = path.read_text(encoding="utf-8")
    kept = [ln for ln in text.splitlines()
            if ln.strip() and not ln.lstrip().startswith("#")]
    if not kept:
        fail(f"{path} is empty (expected a header line: diameter,label)")

    reader = csv.reader(io.StringIO("\n".join(kept)))
    rows = list(reader)
    header = [h.strip().lower() for h in rows[0]]
    try:
        dcol = next(i for i, h in enumerate(header)
                    if h in ("diameter", "diameter_mm", "diameter_in", "dia", "d"))
    except StopIteration:
        fail(f"{path}: header must contain a 'diameter' column "
             f"(expected: diameter,label). Got: {','.join(rows[0])}")
    lcol = header.index("label") if "label" in header else None
    rcol = header.index("row") if "row" in header else None
    ocol = header.index("order") if "order" in header else None

    def cell(row, col):
        return row[col].strip() if col is not None and col < len(row) else ""

    def parse_row(idx, row):
        raw = cell(row, rcol)
        if not raw:
            return None
        try:
            v = int(raw)
        except ValueError:
            fail(f"{path}: data row {idx}: row {raw!r} is not an integer (1 or 2)")
        if v not in (1, 2):
            fail(f"{path}: data row {idx}: row must be 1 or 2, got {v}")
        return v

    def parse_order(idx, row):
        raw = cell(row, ocol)
        if not raw:
            return None
        try:
            return int(raw)
        except ValueError:
            fail(f"{path}: data row {idx}: order {raw!r} is not an integer")

    cyls = []
    for idx, row in enumerate(rows[1:], start=2):
        if not row or all(not c.strip() for c in row):
            continue
        if dcol >= len(row):
            fail(f"{path}: data row {idx}: missing diameter value")
        raw_d = row[dcol].strip().replace(",", "")  # tolerate 42,5 style
        try:
            d = float(raw_d)
        except ValueError:
            fail(f"{path}: data row {idx}: diameter {row[dcol]!r} is not a number")
        if d <= 0:
            fail(f"{path}: data row {idx}: diameter must be > 0, got {d}")
        label = cell(row, lcol)
        label = label.replace("\n", " ").replace("\r", " ")
        cyls.append((d, label, parse_row(idx, row), parse_order(idx, row)))
    if not cyls:
        fail(f"{path}: no cylinder rows found")

    given = [c for c in cyls if c[2] is not None]
    if given and len(given) != len(cyls):
        missing = next(i for i, c in enumerate(cyls, start=2) if c[2] is None)
        fail(f"{path}: data row {missing} has no 'row' value, but other rows do. "
             f"Give every row a row number (1 or 2), or none at all.")
    for r in (1, 2):
        if given and not any(c[2] == r for c in cyls):
            fail(f"{path}: explicit layout given but row {r} is empty; both rows "
                 f"must have at least one cylinder")
    # 'order' is all-or-nothing per row. A partial order has no single sensible
    # meaning (does the one stated socket move, or do the unstated ones shift?),
    # so require the whole row to be ordered.
    for r in (1, 2):
        members = [c for c in cyls if c[2] == r]
        with_order = [c for c in members if c[3] is not None]
        if with_order and len(with_order) != len(members):
            fail(f"{path}: row {r} has an 'order' on some rows but not all; "
                 f"give every socket in the row an order, or none")
        if with_order and len({c[3] for c in with_order}) != len(with_order):
            fail(f"{path}: row {r} has duplicate 'order' values; orders must be "
                 f"unique within a row")
    return cyls


def scad_escape(s: str) -> str:
    return (s.replace("\\", "\\\\").replace('"', '\\"')
             .replace("\n", " ").replace("\r", " "))


def emit(cyls, units: str, src_name: str) -> str:
    """Render cylinders.scad.

    `cyls` is [(d, label, row, order)] with row/order possibly None. When every
    row is given we emit data_layout="explicit" plus rack_rows (indices into
    rack_data, in placement order per row); otherwise "auto", which leaves
    rack.scad to sort and split the data itself.
    """
    explicit = bool(cyls) and all(c[2] is not None for c in cyls)
    lines = [
        f"// GENERATED by tools/csv_to_scad.py from {src_name} - do not edit by hand.",
        f"// Regenerate after editing the CSV:",
        f"//     python3 tools/csv_to_scad.py --units {units} -o cylinders.scad {src_name}",
        f'data_units = "{units}";',
        f'data_layout = "{"explicit" if explicit else "auto"}";',
        "rack_data = [",
    ]
    for d, label, _, _ in cyls:
        lines.append(f'    [{d:g}, "{scad_escape(label)}"],')
    lines.append("];")
    if explicit:
        lines.append("rack_rows = [")
        for r in (1, 2):
            members = [i for i, c in enumerate(cyls) if c[2] == r]
            lines.append("    [" + ", ".join(str(i) for i in members) + "],")
        lines.append("];")
    return "\n".join(lines) + "\n"


def row_width(ds, gap):
    """Even-pitch width of a row, mirroring rack.scad."""
    return ((len(ds) - 1) * (max(ds) + gap) + (ds[0] + ds[-1]) / 2
            if ds else 0.0)


def optimal_split(hole_ds, gap):
    """Contiguous split minimising max(row1_width, row2_width). Returns split."""
    n = len(hole_ds)
    if n <= 1:
        return n
    best_s, best_c = 1, None
    for s in range(1, n):
        c = max(row_width(hole_ds[:s], gap), row_width(hole_ds[s:], gap))
        if best_c is None or c < best_c - 1e-12:
            best_c, best_s = c, s
    return best_s


def explicit_layout(cyls):
    """True when every cylinder carries an explicit row number."""
    return bool(cyls) and all(c[2] is not None for c in cyls)


def check_fit(cyls, args, gap, clearance, label_size, front_margin, chamfer,
              no_spread=False):
    """Approximate label overlap warnings. Advisory only - OpenSCAD has no
    text metrics, so this is the only place fit can be checked."""
    warnings = []
    if args.rows < 1 or args.rows > 2:
        fail("--rows must be 1 or 2")

    if label_size > front_margin:
        warnings.append(
            f"label_size {label_size:g} exceeds the front strip depth "
            f"{front_margin:g}; labels will overhang the strip")

    n = len(cyls)
    hole_ds = [d + clearance for d, _, _, _ in cyls]

    # row_slices: list of (indices, hole_ds) per row, in PLACEMENT order --
    # exactly what rack.scad lays out, so the warnings describe the real model.
    if explicit_layout(cyls):
        row_slices = []
        for r in (1, 2):
            idxs = [i for i, c in enumerate(cyls) if c[2] == r]
            row_slices.append((idxs, [hole_ds[i] for i in idxs]))
        counts = [len(i) for i, _ in row_slices]
    else:
        if args.rows == 1 or n <= 1:
            counts = [n]
        else:
            s = optimal_split(hole_ds, gap)
            counts = [s, n - s]
        # Per-row even spacing (mirrors rack.scad): each row's pitch is set by
        # that row's largest hole, so smaller holes get wider edge gaps.
        row_slices, start = [], 0
        for c in counts:
            row_slices.append((list(range(start, start + c)),
                               hole_ds[start:start + c]))
            start += c

    overall = max(row_width(ds, gap) for _, ds in row_slices) + 2 * gap
    # With spread_rows on (rack.scad default) each row spans the full usable
    # width, so its pitch comes from the space available rather than from its own
    # widest hole. Mirror that here or the warnings describe the wrong spacing.
    usable = overall - 2 * gap

    for row_i, (idxs, ds) in enumerate(row_slices):
        if not ds:
            continue
        pitch = max(ds) + gap
        if not no_spread and len(ds) >= 2:
            pitch = (usable - (ds[0] + ds[-1]) / 2) / (len(ds) - 1)
        # Serpentine placement, mirroring rack.scad: even rows (front row = 0)
        # fill right-to-left, odd rows left-to-right. idxs = global indices in
        # left-to-right position order.
        # Serpentine in both modes, mirroring rack.scad: front rows fill
        # right-to-left, back rows left-to-right. Skipping it for an explicit
        # layout made these warnings describe the opposite order to the model.
        if row_i % 2 == 0:
            idxs = list(reversed(idxs))
        lr_ds = [hole_ds[j] for j in idxs]
        row_w = row_width(lr_ds, gap)
        x = (overall - row_w) / 2
        centers = [x + lr_ds[0] / 2 + k * pitch for k in range(len(lr_ds))]
        for k, j in enumerate(idxs):
            label = cyls[j][1]
            if not label:
                continue
            w = TEXT_WIDTH_FACTOR * label_size * len(label)
            if k + 1 < len(idxs):
                label2 = cyls[idxs[k + 1]][1]
                w2 = TEXT_WIDTH_FACTOR * label_size * len(label2) if label2 else 0.0
                if (w + w2) / 2 > pitch:
                    warnings.append(
                        f"labels {label!r} and {label2!r} may overlap in row "
                        f"{row_i + 1} (est. {(w + w2) / 2:g} > pitch {pitch:g}); "
                        f"shorten them or lower label_size")
            if w > row_w:
                warnings.append(
                    f"label {label!r} is wider (est. {w:g}) than row "
                    f"{row_i + 1} ({row_w:g}); it may spill past the rack ends")
            if centers[k] - w / 2 < -1e-9 or centers[k] + w / 2 > overall + 1e-9:
                warnings.append(
                    f"label {label!r} may extend past the rack ends "
                    f"(est. width {w:g}, overall length {overall:g})")
    return counts, warnings


def main(argv=None):
    args = parse_args(argv if argv is not None else sys.argv[1:])
    u = args.units
    gap = args.gap if args.gap is not None else from_mm(DEFAULT_GAP_MM, u)
    clearance = args.clearance if args.clearance is not None else from_mm(DEFAULT_CLEARANCE_MM, u)
    label_size = args.label_size if args.label_size is not None else from_mm(DEFAULT_LABEL_SIZE_MM, u)
    chamfer = args.chamfer if args.chamfer is not None else from_mm(DEFAULT_CHAMFER_MM, u)
    front_margin = args.front_margin if args.front_margin is not None \
        else label_size + 2 * chamfer

    cyls = read_cylinders(args.csv_file)
    explicit = bool(cyls) and all(c[2] is not None for c in cyls)
    if explicit:
        # Placement is the CSV's business: keep CSV order within each row, or
        # follow `order` where given. No diameter sort -- that is the point.
        ordered = []
        for r in (1, 2):
            members = [c for c in cyls if c[2] == r]
            if any(c[3] is not None for c in members):
                members.sort(key=lambda c: (c[3] is None, c[3]))
            ordered.extend(members)
        cyls = ordered
    else:
        cyls.sort(key=lambda c: c[0])  # smallest to largest (stable for ties)
    out = args.output or args.csv_file.with_suffix(".scad")

    counts, warnings = ([], [])
    if not args.no_warn:
        counts, warnings = check_fit(cyls, args, gap, clearance, label_size,
                                     front_margin, chamfer,
                                     no_spread=args.no_spread)

    out.write_text(emit(cyls, u, args.csv_file.name), encoding="utf-8")

    n = len(cyls)
    ds = [d for d, _, _, _ in cyls]
    layout = "explicit" if explicit_layout(cyls) else "auto"
    print(f"{args.csv_file.name} -> {out.name} (units={u}, {n} cylinder"
          f"{'s' if n != 1 else ''}, layout={layout})")
    if counts:
        print(f"rows: {counts} (informational, must match rack.scad)")
    print(f"diameter range: {min(ds):g} .. {max(ds):g} (+ clearance {clearance:g})")
    for w in warnings:
        print(f"warning: {w}", file=sys.stderr)
    return 0


if __name__ == "__main__":
    sys.exit(main())
