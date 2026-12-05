"""Report figures from results.json -> fig_*.svg"""
import json
import os

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt  # noqa: E402
import numpy as np  # noqa: E402

os.chdir(os.path.dirname(os.path.abspath(__file__)))
R = json.load(open("results.json"))
BLUE, ORANGE, AQUA, GRAY = "#257de0", "#f47230", "#00b894", "#a3a3a3"
TEXT, TEXT2, GRID = "#191919", "#666666", "#e6e6e6"
plt.rcParams.update({"font.family": "DejaVu Sans", "font.size": 9, "text.color": TEXT, "axes.labelcolor": TEXT2,
                     "xtick.color": TEXT2, "ytick.color": TEXT2, "axes.edgecolor": GRID, "svg.fonttype": "none"})


def clean(ax, grid="x"):
    for s in ["top", "right", "left"]:
        ax.spines[s].set_visible(False)
    ax.spines["bottom"].set_color("#cfcfcf")
    ax.grid(axis=grid, color=GRID, lw=0.8)
    ax.set_axisbelow(True)
    ax.tick_params(length=0)


# ---------- Fig 1: Iteration 4, change vs midterm with 95% CI ----------
rows = [r for r in R["it4"][1:]]
rows.sort(key=lambda r: r["diff"])
fig, ax = plt.subplots(figsize=(6.6, 3.7))
for i, r in enumerate(rows):
    c = BLUE if r.get("group") == "model" else ORANGE
    lo, hi = [100 * v for v in r["diff_ci"]]
    ax.plot([lo, hi], [i, i], color=c, lw=2, solid_capstyle="round")
    ax.plot(100 * r["diff"], i, "o", ms=7, color=c, mec="white", mew=1.5)
ax.axvline(0, color="#7a7a7a", lw=1)
ax.set_yticks(range(len(rows)))
lab = [r["name"].replace("Emotion model: ", "").replace("Score: ", "") for r in rows]
ax.set_yticklabels([l[0].upper() + l[1:] for l in lab])
ax.set_xlabel("Change in match@5 vs the midterm hybrid (points, 95% CI)")
clean(ax)
ax.plot([], [], "o", color=BLUE, label="Different emotion model")
ax.plot([], [], "o", color=ORANGE, label="Different scoring")
ax.legend(loc="lower center", bbox_to_anchor=(0.35, 1.0), ncol=2, frameon=False, fontsize=8)
fig.tight_layout()
fig.savefig("fig_it4.svg")

# ---------- Fig 2: confusion of the face reading ----------
E = ["anger", "disgust", "fear", "happy", "neutral", "sad", "surprise"]
C = np.array(R["confusion"], dtype=float)
Cn = C / C.sum(1, keepdims=True)
fig, ax = plt.subplots(figsize=(3.9, 3.3))
from matplotlib.colors import LinearSegmentedColormap  # noqa: E402
cmap = LinearSegmentedColormap.from_list("blue", ["#f3f8fe", "#9cc4f2", BLUE, "#0b3f86"])
ax.imshow(Cn, cmap=cmap, vmin=0, vmax=0.8)
for i in range(7):
    for j in range(7):
        if C[i, j]:
            ax.text(j, i, int(C[i, j]), ha="center", va="center", fontsize=8,
                    color="white" if Cn[i, j] > 0.4 else TEXT)
ax.set_xticks(range(7))
ax.set_xticklabels(E, rotation=45, ha="right")
ax.set_yticks(range(7))
ax.set_yticklabels(E)
ax.set_xlabel("Emotion model reads")
ax.set_ylabel("True expression")
for s in ax.spines.values():
    s.set_visible(False)
ax.tick_params(length=0)
fig.tight_layout()
fig.savefig("fig_confusion.svg")

# ---------- Fig 3: Iteration 5, suggested words ----------
it5 = R["it5"]
k = [r["k"] for r in it5]
m = [100 * r["test"] for r in it5]
lo = [100 * r["ci"][0] for r in it5]
hi = [100 * r["ci"][1] for r in it5]
fig, ax = plt.subplots(figsize=(4.6, 2.9))
ax.fill_between(k, lo, hi, color=BLUE, alpha=0.12, lw=0)
ax.plot(k, m, color=BLUE, lw=2)
ax.plot(k, m, "o", color=BLUE, ms=7, mec="white", mew=1.5)
for x, y, r in zip(k, m, it5):
    lab = f"{y:.1f}%" if r["k"] == 0 else f"{y:.1f}%\n({100 * r['coverage']:.0f}% fixable)"
    ax.annotate(lab, (x, y), textcoords="offset points", xytext=(0, 9), ha="center", fontsize=7.5, color=TEXT)
ax.set_xticks(k)
ax.set_xticklabels(["none\n(midterm)", "1", "2", "3", "4"])
ax.set_xlabel("Face words offered to pick from")
ax.set_ylabel("Expression match@5 (%)")
ax.set_ylim(25, 50)
clean(ax, "y")
fig.tight_layout()
fig.savefig("fig_it5.svg")

# ---------- Fig 4: Iteration 6, conditions ----------
it6 = R["it6"]
names = {"clean": "Clean", "blur": "Blur", "lowres": "Low-res", "jpeg": "JPEG q12", "framed": "Webcam\nframe",
         "dim": "Dim\nlight", "framed_dim": "Frame\n+ dim"}
x = np.arange(len(it6))
wd = 0.26
fig, ax = plt.subplots(figsize=(6.6, 2.9))
series = [("CLIP B/32 (baseline)", "clip", GRAY), ("Midterm hybrid", "midterm", BLUE), ("+ face crop & low-light fix", "final", ORANGE)]
for n, (lab, key, col) in enumerate(series):
    v = [100 * r[key] for r in it6]
    ax.bar(x + (n - 1) * (wd + 0.02), v, wd, color=col, label=lab, edgecolor="white", linewidth=1)
ax.set_xticks(x)
ax.set_xticklabels([names[r["cond"]] for r in it6])
ax.set_ylabel("Expression match@5 (%)")
ax.axhline(11.1, color="#7a7a7a", lw=1, ls=(0, (3, 3)))
ax.text(-0.45, 12.0, "random 11.1%", ha="left", fontsize=7.5, color=TEXT2, bbox=dict(fc="white", ec="none", pad=1))
clean(ax, "y")
ax.legend(frameon=False, ncol=3, fontsize=8, loc="upper center", bbox_to_anchor=(0.5, 1.16))
fig.tight_layout()
fig.savefig("fig_it6.svg")
print("ok")
