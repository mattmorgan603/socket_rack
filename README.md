# socket_rack

Parametric [OpenSCAD](https://openscad.org/) model of a two-row rack for a set of
impact sockets, generated from a CSV of socket diameters.

`tools/build.py` turns a CSV into a **two-colour 3MF** — the printed base plus a
flush engraved-label inlay — ready to slice in Bambu Studio or OrcaSlicer.

## Requirements

- OpenSCAD (`openscad` on your `PATH`)
- Python 3 (standard library only)

## Usage

```sh
python3 tools/build.py                       # craftsman_sae_impact.csv -> craftsman_sae_impact.3mf
python3 tools/build.py other_sockets.csv     # -> other_sockets.3mf (beside that CSV)
python3 tools/build.py --units mm            # data is in millimetres
python3 tools/build.py --reuse               # fast rebuild (~30 s; keeps the base STL)
```

The output is written **next to the CSV, named after it**. A full build takes
~2.5 min (the base render's two Minkowski sums dominate); `--reuse` brings an
unchanged rebuild down to ~30 s. Run `python3 tools/build.py --help` for all
options (`--base-color`, `--label-color`, `--define`, `-q`, ...).

### CSV format

Header `diameter,label`, one socket per line; `#` comments and empty labels are
allowed. Diameters are unitless — pass `--units mm|inch` (default `inch`) to
match your data. Line order does not matter (the generator sorts by diameter).

```csv
diameter,label
0.885,3/8
0.885,7/16
...
1.500,1-1/16
```

## Layout

| Path | Purpose |
| --- | --- |
| `rack.scad` | The model (includes the fixed-name `cylinders.scad`). |
| `tools/build.py` | One-command build: regenerate data, render, pack the two-colour 3MF. |
| `tools/csv_to_scad.py` | CSV -> `cylinders.scad`. |
| `tools/make_colored_3mf.py` | Renders `base` + `labels` and packs the two-colour 3MF. |
| `tools/validate_3mf.py` | Loads a 3MF via the system lib3mf (best effort). |
| `AGENTS.md` | Detailed design notes, geometry decisions and colour-pipeline details. |

Generated files (`cylinders.scad`, `*.3mf`, `*.stl`) are git-ignored — the model
is always produced from the CSV.
