"""The benchmark's emotion-model ranking, as bench.py runs it, on the downloaded benchmark data; the parity reference.

    python bench_reference.py --data DATA_DIR --weights WEIGHTS_DIR --out reference.json [--dump-pixels DIR]

DATA_DIR comes from fetch_benchmark_data.py. The JSON holds, per gallery and query image: the face box the res10
detector found (before the crop's rounding) and the HSEmotion probabilities of the crop (or the whole image); and per
test query: the top 5 by prob_sim and whether each matches the label (expression match@5).
"""
import argparse
import os
import sys
import time

import numpy as np
import pandas as pd

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import emotion_common as ec  # noqa: E402


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--data", required=True)
    ap.add_argument("--weights", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--dump-pixels", help="also write each decoded image as raw RGB (for model-only parity)")
    args = ap.parse_args()

    import onnxruntime as ort
    D = lambda *p: os.path.join(args.data, *p)  # noqa: E731

    # ---------- data (bench.py) ----------
    g = pd.read_csv(D("gallery.csv"))
    g["file"] = g["file"].map(lambda f: D("gallery", os.path.basename(f)))
    labels = dict(l.split() for l in open(D("gallery_labels.txt")).read().split("\n") if l.strip())
    g["labels"] = g["id"].map(lambda k: set(labels[k].split(";")))
    g = g[g["file"].map(os.path.exists)].reset_index(drop=True)
    q = pd.read_csv(D("queries_sample.csv"))
    q["file"] = q["image"].map(lambda f: D("queries", f))
    q = q[q["file"].map(os.path.exists)].reset_index(drop=True)
    rng = np.random.RandomState(5210)
    q["split"] = "test"
    for e, idx in q.groupby("emotion").groups.items():
        idx = list(idx)
        rng.shuffle(idx)
        q.loc[idx[: len(idx) // 2], "split"] = "dev"
    G_imgs = [ec.load(f) for f in g["file"]]
    Q_imgs = [ec.load(f) for f in q["file"]]
    print(f"gallery={len(g)} queries={len(q)} dev={sum(q.split == 'dev')} test={sum(q.split == 'test')}", flush=True)

    det = ec.FaceDetector(args.weights)
    G_box = [det.largest_face_box(im) for im in G_imgs]
    Q_box = [det.largest_face_box(im) for im in Q_imgs]
    Gf = [im if b is None else im.crop(b) for im, b in zip(G_imgs, G_box)]
    Qf = [im if b is None else im.crop(b) for im, b in zip(Q_imgs, Q_box)]
    G_has = np.array([b is not None for b in G_box])
    print("faces found: gallery", int(G_has.sum()), "/", len(g), " queries",
          sum(b is not None for b in Q_box), "/", len(q), flush=True)

    # ---------- HSEmotion ----------
    sess = ort.InferenceSession(ec.fetch("hsemotion", args.weights), providers=["CPUExecutionProvider"])
    name = sess.get_inputs()[0].name

    def hse(imgs):
        out = []
        for im in imgs:
            logits = sess.run(None, {name: ec.hse_input(im)})[0][0]
            p = np.exp(logits - logits.max())
            out.append(p / p.sum())
        return np.array(out, dtype="float32")

    H_G, H_Q = hse(Gf), hse(Qf)
    S = ec.prob_sim(H_Q, H_G)

    lab = q["emotion"].values
    test = np.where(q.split == "test")[0]
    dev = np.where(q.split == "dev")[0]

    def per_query(score, idx, k=5):
        return np.array([np.mean([lab[i] in g["labels"].iloc[j] for j in np.argsort(-score[i])[:k]]) for i in idx])

    def macro(score, idx):
        v = per_query(score, idx)
        e = lab[idx]
        return float(np.mean([v[e == c].mean() for c in ec.EMOS]))

    results = {
        "emotion_p5_test": float(per_query(S, test).mean()), "emotion_p5_macro_test": macro(S, test),
        "emotion_p5_dev": float(per_query(S, dev).mean()),
    }
    print({k: round(v, 4) for k, v in results.items()}, flush=True)

    # ---------- latency (a held face: detector + HSEmotion, gallery precomputed) ----------
    def once(im):
        return ec.prob_sim(hse([det.largest_face(im) or im]), H_G)

    idx = list(range(0, len(Q_imgs), max(1, len(Q_imgs) // 12)))[:12]
    once(Q_imgs[0])
    ts = []
    for i in idx:
        t = time.perf_counter()
        once(Q_imgs[i])
        ts.append(time.perf_counter() - t)
    results["latency_held_search_s"] = float(np.mean(ts))
    print("latency", results["latency_held_search_s"], flush=True)

    if args.dump_pixels:
        os.makedirs(args.dump_pixels, exist_ok=True)
        for kind, imgs in (("gallery", G_imgs), ("query", Q_imgs)):
            for i, im in enumerate(imgs):
                with open(os.path.join(args.dump_pixels, f"{kind}_{i}.rgb"), "wb") as f:
                    f.write(np.asarray(im, dtype=np.uint8).tobytes())

    def item(kind, i, path, im, box, emo):
        return {"kind": kind, "index": int(i), "file": os.path.relpath(path, args.data),
                "size": [int(v) for v in im.size],
                "box": None if box is None else [float(v) for v in box], "emo": emo.tolist()}

    images = [item("gallery", i, g["file"][i], G_imgs[i], G_box[i], H_G[i]) for i in range(len(g))]
    images += [item("query", i, q["file"][i], Q_imgs[i], Q_box[i], H_Q[i]) for i in range(len(q))]
    ec.write_json(args.out, {
        # A small sample can leave a class empty (NaN): those are left out, JSON has no NaN.
        "results": {k: v for k, v in results.items() if np.isfinite(v)},
        "gallery": [{"id": g["id"][i], "file": os.path.relpath(g["file"][i], args.data),
                     "labels": sorted(g["labels"][i]), "has_face": bool(G_has[i])} for i in range(len(g))],
        "queries": [{"file": os.path.relpath(q["file"][i], args.data), "emotion": lab[i], "split": q["split"][i]}
                    for i in range(len(q))],
        "top5": {int(i): [g["id"][j] for j in np.argsort(-S[i])[:5]] for i in test},
        "images": images,
    })
    print("wrote", args.out)


if __name__ == "__main__":
    main()
