"""Convert AutoEq ParametricEQ.txt results into TrueOut's compact profile bundle.
Usage: python3 scripts/build_profiles.py <path/to/AutoEq/results> Resources/profiles.json
"""
import json, os, re, sys

root, out = sys.argv[1], sys.argv[2]
TYPES = {"PK": 0, "LSC": 1, "HSC": 2}
line_re = re.compile(r"Filter \d+: ON (PK|LSC|HSC) Fc ([\d.]+) Hz Gain ([-\d.]+) dB Q ([\d.]+)")
prio = {"oratory1990": 0, "crinacle": 1, "Rtings": 2, "Innerfidelity": 3}
items = []
for src in sorted(os.listdir(root)):
    sdir = os.path.join(root, src)
    if not os.path.isdir(sdir):
        continue
    for dp, _, files in os.walk(sdir):
        for fn in files:
            if not fn.endswith(" ParametricEQ.txt"):
                continue
            rel = os.path.relpath(dp, sdir).split(os.sep)
            cat = rel[0] if len(rel) > 1 else ""
            name = fn[: -len(" ParametricEQ.txt")]
            pre, filt = 0.0, []
            with open(os.path.join(dp, fn), encoding="utf-8", errors="ignore") as fh:
                for ln in fh:
                    if ln.startswith("Preamp:"):
                        pre = float(ln.split()[1])
                    m = line_re.search(ln)
                    if m:
                        filt.append([TYPES[m[1]], round(float(m[2]), 1),
                                     round(float(m[3]), 2), round(float(m[4]), 3)])
            if filt:
                items.append({"id": f"{src}/{cat}/{name}", "n": name, "s": src,
                              "c": cat, "p": pre, "f": filt})
items.sort(key=lambda x: (x["n"].lower(), prio.get(x["s"], 9), x["s"], x["c"]))
with open(out, "w") as fh:
    json.dump({"source": "AutoEq (github.com/jaakkopasanen/AutoEq), MIT", "profiles": items},
              fh, separators=(",", ":"))
print(len(items), "profiles")
