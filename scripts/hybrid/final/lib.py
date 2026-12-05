"""Scoring and metrics over cached features (feats.py)."""
import os

import numpy as np
import pandas as pd

HERE = os.path.dirname(os.path.abspath(__file__))
EMOS = ["anger", "disgust", "fear", "happiness", "neutral", "sadness", "surprise"]
HSE = ["anger", "contempt", "disgust", "fear", "happiness", "neutral", "sadness", "surprise"]

gm = pd.read_csv(os.path.join(HERE, "gallery_meta.csv"))
qm = pd.read_csv(os.path.join(HERE, "query_meta.csv"))
GL = [set(s.split(";")) for s in gm["labels"]]
LAB = qm["emotion"].values
DEV = np.where(qm.split == "dev")[0]
TEST = np.where(qm.split == "test")[0]
G = dict(np.load(os.path.join(HERE, "feats_gallery.npz")))
REL = np.array([[LAB[i] in GL[j] for j in range(len(GL))] for i in range(len(LAB))], dtype=float)


def Q(cond="clean"):
    return dict(np.load(os.path.join(HERE, f"feats_q_{cond}.npz")))


def zs(emb, T, temp=100.0):
    z = temp * emb @ T.T
    z -= z.max(1, keepdims=True)
    p = np.exp(z)
    return p / p.sum(1, keepdims=True)


def tv(a, b):
    return 1 - 0.5 * np.abs(a[:, None, :] - b[None, :, :]).sum(-1)


def sharpen(p, t):
    if t == 1.0:
        return p
    z = np.log(np.clip(p, 1e-8, 1)) / t
    z -= z.max(-1, keepdims=True)
    e = np.exp(z)
    return e / e.sum(-1, keepdims=True)


def emo_of(F, models, flip=False):
    ps = []
    for m in models:
        p = F[f"emo_{m}"]
        if flip:
            p = (p + F[f"emoflip_{m}"]) / 2
        ps.append(p)
    return np.mean(ps, 0)


def scores(q, cfg, g=G):
    c = {"models": ["b0_vgaf"], "flip": False, "w": 0.2, "sim": "tv", "temp": 1.0, "zs": "T1",
         "visual": "full", "face_thresh": 0.0, "prior": 0.0, "fusion": "score"}
    c.update(cfg)
    # visual
    qv = q["full"].copy()
    if c["visual"] == "adaptive":  # small face in the frame: describe the face crop, not the room
        small = q["has"] & (q["box_frac"] < c["face_thresh"])
        qv[small] = q["face"][small]
    elif c["visual"] == "face":
        qv = q["face"]
    visual = (qv @ g["full"].T + 1) / 2
    # expression
    qe, ge = emo_of(q, c["models"], c["flip"]), emo_of(g, c["models"], c["flip"])
    if c["prior"]:
        prior = ge[g["has"]].mean(0)
        ge = ge / prior ** c["prior"]
        ge /= ge.sum(1, keepdims=True)
        qe = qe / prior ** c["prior"]
        qe /= qe.sum(1, keepdims=True)
    qe, ge = sharpen(qe, c["temp"]), sharpen(ge, c["temp"])
    T = g[c["zs"]]
    qz, gz = zs(q["face"], T), zs(g["full"], T)
    if c["sim"] == "tv":
        se, sz = tv(qe, ge), tv(qz, gz)
    elif c["sim"] == "dot":
        se, sz = qe @ ge.T, qz @ gz.T
    elif c["sim"] == "bhatt":
        se, sz = np.sqrt(qe) @ np.sqrt(ge).T, np.sqrt(qz) @ np.sqrt(gz).T
    expr = np.where(g["has"][None, :], se, sz)
    if c["fusion"] == "rrf":
        rv = np.argsort(np.argsort(-visual, 1), 1)
        re = np.argsort(np.argsort(-expr, 1), 1)
        k = 20
        return (1 - c["w"]) / (k + rv) + c["w"] / (k + re)
    return (1 - c["w"]) * visual + c["w"] * expr


def clip_only(q, g=G):
    return q["full"] @ g["full"].T


def per_query(S, k=5):
    top = np.argsort(-S, 1)[:, :k]
    return np.take_along_axis(REL, top, 1).mean(1)


def summary(S, idx=TEST):
    v = per_query(S)[idx]
    e = LAB[idx]
    per = {c: float(v[e == c].mean()) for c in EMOS}
    return {"p5": float(v.mean()), "macro": float(np.mean(list(per.values()))), **{f"p5_{c}": per[c] for c in EMOS}}


def boot_ci(S, idx=TEST, n=5000, seed=0):
    v = per_query(S)[idx]
    r = np.random.RandomState(seed)
    m = [v[r.randint(0, len(v), len(v))].mean() for _ in range(n)]
    return float(np.percentile(m, 2.5)), float(np.percentile(m, 97.5))


def paired(S_new, S_old, idx=TEST, n=5000, seed=0):
    d = per_query(S_new)[idx] - per_query(S_old)[idx]
    r = np.random.RandomState(seed)
    m = np.array([d[r.randint(0, len(d), len(d))].mean() for _ in range(n)])
    return float(d.mean()), float(np.percentile(m, 2.5)), float(np.percentile(m, 97.5)), float((m <= 0).mean())
