"""Merge oratory1990's hand-tuned presets from OPRA into TrueOut's profile bundle.

Usage:
  curl -sSL -o /tmp/opra.jsonl https://opra.roonlabs.net/database_v1.jsonl
  python3 scripts/import_opra.py Resources/profiles.json /tmp/opra.jsonl

OPRA (github.com/opra-project/OPRA) data is CC BY-SA 4.0. Only presets authored by
oratory1990 are imported: OPRA's "AutoEQ" presets duplicate what build_profiles.py
already bundles, and its "Rtings/AutoEQ" presets are a dozen target variants of a few
models. Running the script again replaces earlier OPRA entries, so it is idempotent.
"""
import json, sys

bundle_path, opra_path = sys.argv[1], sys.argv[2]
MAX_BANDS = 16  # TO_MAX_BANDS in Sources/DSP/TODSP.h
TYPES = {"peak_dip": 0, "low_shelf": 1, "high_shelf": 2}
CATEGORY = {"over_the_ear": "over-ear", "on_ear": "on-ear", "in_ear": "in-ear", "earbuds": "earbud"}
PRIO = {"oratory1990": 0, "crinacle": 1, "Rtings": 2, "Innerfidelity": 3}

vendors, products, eqs = {}, {}, []
with open(opra_path, encoding="utf-8") as fh:
    for line in fh:
        if not line.strip():
            continue
        x = json.loads(line)
        if x["type"] == "vendor":
            vendors[x["id"]] = x["data"]
        elif x["type"] == "product":
            products[x["id"]] = x["data"]
        elif x["type"] == "eq":
            eqs.append(x)

with open(bundle_path, encoding="utf-8") as fh:
    bundle = json.load(fh)
items = [p for p in bundle["profiles"] if not p["id"].startswith("OPRA/")]
kept_before = len(items)

added, skipped = 0, {"filter type": 0, "too many bands": 0, "no product": 0}
for e in eqs:
    d = e["data"]
    if d.get("author") != "oratory1990" or d.get("type") != "parametric_eq":
        continue
    prod = products.get(d.get("product_id"))
    if not prod or prod.get("vendor_id") not in vendors:
        skipped["no product"] += 1
        continue
    bands = d["parameters"].get("bands", [])
    if any(b.get("type") not in TYPES or "q" not in b or "gain_db" not in b for b in bands):
        skipped["filter type"] += 1
        continue
    if not bands or len(bands) > MAX_BANDS:
        skipped["too many bands"] += 1
        continue
    name = f'{vendors[prod["vendor_id"]]["name"]} {prod["name"]}'
    detail = (d.get("details") or "preset").replace(" • ", ", ")
    items.append({
        "id": f'OPRA/{e["id"]}',
        "n": name,
        "s": "oratory1990",
        "c": f"{detail} · via OPRA",
        "p": float(d["parameters"].get("gain_db", 0.0)),
        "f": [[TYPES[b["type"]], round(float(b["frequency"]), 1),
               round(float(b["gain_db"]), 2), round(float(b["q"]), 3)] for b in bands],
    })
    added += 1

items.sort(key=lambda x: (x["n"].lower(), PRIO.get(x["s"], 9), x["s"], x["c"]))
bundle["source"] = ("AutoEq (github.com/jaakkopasanen/AutoEq), MIT; "
                    "oratory1990 presets via OPRA (github.com/opra-project/OPRA), CC BY-SA 4.0")
bundle["profiles"] = items
with open(bundle_path, "w", encoding="utf-8") as fh:
    json.dump(bundle, fh, separators=(",", ":"))
print(f"{kept_before} existing + {added} OPRA = {len(items)} profiles; skipped {skipped}")
