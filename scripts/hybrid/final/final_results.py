"""All numbers in the final report: python final_results.py -> results.json"""
import json
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
os.chdir(os.path.dirname(os.path.abspath(__file__)))
import lib  # noqa: E402

R = {}
q = lib.Q("clean")
BASE = lib.scores(q, {})


def row(name, S, extra=None):
    sm = lib.summary(S)
    d = lib.paired(S, BASE)
    r = {"name": name, "test": sm["p5"], "macro": sm["macro"], "dev": lib.summary(S, lib.DEV)["p5"],
         "ci": lib.boot_ci(S), "diff": d[0], "diff_ci": [d[1], d[2]], "p_le0": d[3],
         **{k: v for k, v in sm.items() if k.startswith("p5_")}}
    if extra:
        r.update(extra)
    return r


# ---------- Iteration 4: fix disgust / fear with better scoring or a better emotion model ----------
it4 = [row("Midterm hybrid (B/32 + HSEmotion B0-VGAF, w=0.2)", BASE, {"ms": float(q["t_b0_vgaf"]) * 1000})]
for name, cfg in [("Score: expected agreement (dot) instead of 1-TV", {"sim": "dot"}),
                  ("Score: soften probabilities (T=2)", {"temp": 2.0}),
                  ("Score: divide out the gallery's emotion prior", {"prior": 0.5}),
                  ("Score: 6-prompt zero-shot ensemble", {"zs": "Tens"}),
                  ("Score: rank fusion (RRF) instead of score fusion", {"fusion": "rrf", "w": 0.5}),
                  ("Test-time flip (average face + mirrored face)", {"flip": True})]:
    it4.append(row(name, lib.scores(q, cfg), {"group": "scoring"}))
for name, ms, w in [("Emotion model: HSEmotion B0-AFEW", ["b0_afew"], 0.2),
                    ("Emotion model: HSEmotion B0 multi-task (VA)", ["b0_va_mtl"], 0.2),
                    ("Emotion model: HSEmotion B2 (8 classes)", ["b2_8"], 0.3),
                    ("Emotion model: HSEmotion B2 (7 classes)", ["b2_7"], 0.2),
                    ("Ensemble: B0-VGAF + B2", ["b0_vgaf", "b2_8"], 0.3),
                    ("Ensemble: all five", ["b0_vgaf", "b0_afew", "b0_va_mtl", "b2_8", "b2_7"], 0.2)]:
    S = lib.scores(q, {"models": ms, "w": w})
    it4.append(row(name, S, {"group": "model", "ms": float(sum(q[f"t_{m}"] for m in ms)) * 1000, "w": w}))
R["it4"] = it4

# emotion accuracy of each model on the query faces (7 classes, contempt counted as neutral)
idx8 = {e: lib.HSE.index(e) for e in lib.EMOS}
acc = {}
for m in ["b0_vgaf", "b0_afew", "b0_va_mtl", "b2_8", "b2_7"]:
    p = q[f"emo_{m}"].copy()
    p[:, idx8["neutral"]] += p[:, 1]
    p[:, 1] = 0
    acc[m] = float(np.mean(p.argmax(1) == np.array([idx8[e] for e in lib.LAB])))
R["emo_acc"] = acc

# where the error is: replace one side's reading with the true label
def onehot_q():
    p = np.zeros((len(lib.LAB), 8))
    for i, e in enumerate(lib.LAB):
        p[i, idx8[e]] = 1
    return p


def onehot_g():
    p = np.zeros((len(lib.GL), 8))
    for j, ls in enumerate(lib.GL):
        ls = [l for l in ls if l in idx8] or ["neutral"]
        for l in ls:
            p[j, idx8[l]] = 1 / len(ls)
    return p


def with_emo(qe=None, ge=None):
    q2, g2 = dict(q), dict(lib.G)
    if qe is not None:
        q2["emo_b0_vgaf"] = qe
    if ge is not None:
        g2["emo_b0_vgaf"] = ge
    return lib.scores(q2, {}, g=g2)


R["oracle"] = [row("Both read by the model (midterm)", BASE),
               row("Meme side replaced by the human label", with_emo(ge=onehot_g())),
               row("Face side replaced by the true label", with_emo(qe=onehot_q())),
               row("Both sides replaced", with_emo(onehot_q(), onehot_g()))]

# confusion of the query reading (rows = true, cols = predicted, 7 classes)
p = q["emo_b0_vgaf"].copy()
p[:, idx8["neutral"]] += p[:, 1]
pred = p.argmax(1)
conf = [[int(np.sum((lib.LAB == t) & (pred == idx8[c]))) for c in lib.EMOS] for t in lib.EMOS]
R["confusion"] = conf

# ---------- Iteration 5: let the person fix the reading (suggested words) ----------
p7 = q["emo_b0_vgaf"].copy()
p7[:, idx8["neutral"]] += p7[:, 1]
p7[:, 1] = 0
order = np.argsort(-p7, 1)
true = np.array([idx8[e] for e in lib.LAB])
it5 = [row("No suggestions (midterm)", BASE, {"k": 0, "coverage": 0.0})]
for k in [1, 2, 3, 4]:
    hit = (order[:, :k] == true[:, None]).any(1)
    qe = q["emo_b0_vgaf"].copy()
    qe[hit] = np.eye(8)[true[hit]]
    q2 = dict(q)
    q2["emo_b0_vgaf"] = qe
    it5.append(row(f"Top-{k} words offered", lib.scores(q2, {}),
                   {"k": k, "coverage": float(hit[lib.TEST].mean())}))
R["it5"] = it5

# ---------- Iteration 6: webcam-like conditions ----------
lum = dict(np.load("lum.npz"))
DARK = 0.25
conds = ["clean", "blur", "lowres", "jpeg", "framed", "dim", "framed_dim"]
it6 = []
for c in conds:
    qc = lib.Q(c)
    clip = lib.summary(lib.clip_only(qc))["p5"]
    mid = lib.scores(qc, {})
    # fix A: a small face in a wide frame is described by its crop (visual from the face, not the room)
    fixA = lib.scores(qc, {"visual": "adaptive", "face_thresh": 0.8})
    # fix B: a dark frame is brightened before reading (gated on median luminance < DARK)
    qfix = lib.Q(c + "+fix") if c in ("clean", "dim", "framed_dim", "blur", "jpeg") else qc
    dark = lum[c] < DARK
    qb = {k: np.where(dark[:, None] if np.ndim(qc[k]) == 2 else dark, qfix[k], qc[k]) if np.ndim(qc[k]) >= 1 else qc[k]
          for k in qc}
    both = lib.scores(qb, {"visual": "adaptive", "face_thresh": 0.8})
    it6.append({"cond": c, "faces": int(qc["has"].sum()), "faces_fixed": int(qb["has"].sum()),
                "dark_share": float(dark.mean()), "clip": clip,
                "midterm": lib.summary(mid)["p5"], "midterm_dev": lib.summary(mid, lib.DEV)["p5"],
                "fixA": lib.summary(fixA)["p5"], "final": lib.summary(both)["p5"],
                "final_dev": lib.summary(both, lib.DEV)["p5"],
                "final_diff": lib.paired(both, mid)})
R["it6"] = it6

json.dump(R, open("results.json", "w"), indent=1)
for k in ["it4", "oracle", "it5"]:
    print(k)
    for r in R[k]:
        print(f"  {r['name'][:52]:52s} test {r['test']:.3f} dev {r['dev']:.3f} macro {r['macro']:.3f} "
              f"dis {r['p5_disgust']:.3f} fear {r['p5_fear']:.3f} diff {r['diff']:+.3f} "
              f"[{r['diff_ci'][0]:+.3f},{r['diff_ci'][1]:+.3f}] {r.get('coverage', '')} {r.get('ms', '')}")
print("acc", acc)
print("conf", conf)
for r in it6:
    print(r)
