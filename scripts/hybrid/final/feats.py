"""Extracts and caches every feature the final report's Iterations 4-6 need.

    python feats.py --data DATA_DIR --weights WEIGHTS_DIR

DATA_DIR comes from ../fetch_benchmark_data.py. Writes, next to this script: feats_gallery.npz, one
feats_q_<condition>.npz per query condition (clean, the webcam-style degradations and their low-light fix),
gallery_meta.csv, query_meta.csv and lum.npz (each query's median brightness per condition).
The HSEmotion variants are downloaded into WEIGHTS_DIR the first time.
"""
import os
import sys
import time

import numpy as np
import pandas as pd
from PIL import Image, ImageFilter, ImageEnhance

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
import hybrid_common as hc  # noqa: E402

import onnxruntime as ort  # noqa: E402
import open_clip  # noqa: E402
import torch  # noqa: E402

torch.set_num_threads(2)
HERE = os.path.dirname(os.path.abspath(__file__))
DATA = "data"
W = "weights"
HSE_URL = "https://raw.githubusercontent.com/av-savchenko/face-emotion-recognition/main/models/affectnet_emotions/onnx/"

EMO_MODELS = {  # name: (file, input size, n classes used)
    "b0_vgaf": ("enet_b0_8_best_vgaf.onnx", 224, 8),
    "b0_afew": ("enet_b0_8_best_afew.onnx", 224, 8),
    "b0_va_mtl": ("enet_b0_8_va_mtl.onnx", 224, 8),
    "b2_8": ("enet_b2_8.onnx", 260, 8),
    "b2_7": ("enet_b2_7.onnx", 260, 7),
}
# 7-class AffectNet order -> 8-class HSE order (contempt = 0)
MAP7 = [0, 2, 3, 4, 5, 6, 7]

TEMPLATES = ["a photo of a {} face", "a {} face", "a meme of a {} person", "a cartoon of a {} face",
             "a person looking {}", "a close-up of a {} expression"]


def load_data():
    g = pd.read_csv(os.path.join(DATA, "gallery.csv"))
    g["file"] = g["file"].map(lambda f: os.path.join(DATA, "gallery", os.path.basename(f)))
    labels = dict(l.split() for l in open(os.path.join(DATA, "gallery_labels.txt")).read().split("\n") if l.strip())
    g["labels"] = g["id"].map(lambda k: labels[k])
    q = pd.read_csv(os.path.join(DATA, "queries_sample.csv"))
    q["file"] = q["image"].map(lambda f: os.path.join(DATA, "queries", f))
    rng = np.random.RandomState(5210)
    q["split"] = "test"
    for e, idx in q.groupby("emotion").groups.items():
        idx = list(idx)
        rng.shuffle(idx)
        q.loc[idx[: len(idx) // 2], "split"] = "dev"
    return g, q


# ---------- webcam-style degradations (deterministic) ----------
def _bg(size, seed):
    r = np.random.RandomState(seed)
    w, h = size
    # a soft room-like gradient with blotches: wall, window light, shelf
    y = np.linspace(0, 1, h)[:, None, None]
    x = np.linspace(0, 1, w)[None, :, None]
    base = r.uniform(90, 170, 3)[None, None, :] * (0.75 + 0.35 * x) * (0.9 + 0.2 * y)
    img = base + r.normal(0, 6, (h, w, 3))
    for _ in range(4):
        cx, cy, rad = r.randint(0, w), r.randint(0, h), r.randint(w // 10, w // 4)
        yy, xx = np.ogrid[:h, :w]
        m = ((xx - cx) ** 2 + (yy - cy) ** 2) < rad ** 2
        img[m] = img[m] * 0.6 + r.uniform(40, 220, 3) * 0.4
    return Image.fromarray(np.clip(img, 0, 255).astype("uint8"))


def autolight(im):
    """Low-light fix: stretch the 1st-99th luminance percentiles, then gamma so the median sits at 0.45."""
    a = np.asarray(im, dtype="float32") / 255.0
    lum = a @ np.array([0.299, 0.587, 0.114], dtype="float32")
    lo, hi = np.percentile(lum, 1), np.percentile(lum, 99)
    a = np.clip((a - lo) / max(hi - lo, 1e-3), 0, 1)
    med = float(np.median(a @ np.array([0.299, 0.587, 0.114], dtype="float32")))
    if 0.02 < med < 0.98:
        a = a ** (np.log(0.45) / np.log(med))
    return Image.fromarray((a * 255).astype("uint8"))


def degrade(im, cond, seed):
    im = im.convert("RGB")
    if cond.endswith("+fix"):
        return autolight(degrade(im, cond[:-4], seed))
    if cond == "clean":
        return im
    if cond == "dim":  # low light: darker, flatter, sensor noise
        a = np.asarray(im, dtype="float32") / 255.0
        a = (a ** 1.8) * 0.45
        a += np.random.RandomState(seed).normal(0, 0.035, a.shape)
        return Image.fromarray((np.clip(a, 0, 1) * 255).astype("uint8"))
    if cond == "blur":  # motion / focus blur
        return im.filter(ImageFilter.GaussianBlur(radius=max(im.size) / 90))
    if cond == "lowres":  # small webcam face, upscaled
        s = im.size
        return im.resize((56, 56), Image.BILINEAR).resize(s, Image.BILINEAR)
    if cond == "jpeg":
        import io
        b = io.BytesIO()
        im.save(b, "JPEG", quality=12)
        return Image.open(io.BytesIO(b.getvalue())).convert("RGB")
    if cond == "framed":  # webcam framing: 16:9 frame, face takes ~40% of the height, off-centre
        r = np.random.RandomState(seed)
        H = 720
        W_ = 1280
        frame = _bg((W_, H), seed)
        side = int(H * r.uniform(0.38, 0.48))
        face = im.resize((side, side), Image.BICUBIC)
        x0 = int(W_ / 2 - side / 2 + r.uniform(-0.15, 0.15) * W_)
        y0 = int(H * r.uniform(0.18, 0.35))
        frame.paste(face, (x0, y0))
        return frame
    if cond == "framed_dim":
        return degrade(degrade(im, "framed", seed), "dim", seed)
    raise ValueError(cond)


CONDS = ["clean", "dim", "blur", "lowres", "jpeg", "framed", "framed_dim", "clean+fix", "dim+fix", "framed_dim+fix", "blur+fix", "jpeg+fix"]


class Extractor:
    def __init__(self):
        self.det = hc.FaceDetector(W)
        self.model, _, self.pre = open_clip.create_model_and_transforms(hc.CLIP_ARCH, pretrained=hc.fetch("clip", W))
        self.model.eval()
        tok = open_clip.get_tokenizer(hc.CLIP_ARCH)
        with torch.inference_mode():
            enc = lambda p: torch.nn.functional.normalize(self.model.encode_text(tok(p)), dim=-1).numpy()  # noqa
            self.T1 = enc(hc.PROMPTS)
            ens = []
            for e in hc.EMOS:
                t = enc([tpl.format(hc.ADJ[e]) for tpl in TEMPLATES]).mean(0)
                ens.append(t / np.linalg.norm(t))
            self.Tens = np.stack(ens)
        self.sess = {}
        for k, (f, size, n) in EMO_MODELS.items():
            path = os.path.join(W, f)
            if not os.path.exists(path):
                import urllib.request
                urllib.request.urlretrieve(HSE_URL + f, path)
            s = ort.InferenceSession(path, providers=["CPUExecutionProvider"])
            self.sess[k] = (s, s.get_inputs()[0].name, size, n)

    @torch.inference_mode()
    def embed(self, imgs, bs=16):
        out = []
        for i in range(0, len(imgs), bs):
            x = torch.stack([self.pre(im) for im in imgs[i:i + bs]])
            out.append(torch.nn.functional.normalize(self.model.encode_image(x), dim=-1).numpy())
        return np.concatenate(out).astype("float32")

    def emo(self, key, imgs, flip=False):
        s, name, size, n = self.sess[key]
        out = []
        for im in imgs:
            if flip:
                im = im.transpose(Image.FLIP_LEFT_RIGHT)
            x = np.asarray(im.resize((size, size)), dtype="float32") / 255.0
            x = (x - [0.485, 0.456, 0.406]) / [0.229, 0.224, 0.225]
            logits = s.run(None, {name: x.transpose(2, 0, 1)[None].astype("float32")})[0][0][:n]
            p = hc.softmax(logits)
            if n == 7:
                p8 = np.zeros(8)
                p8[MAP7] = p
                p = p8
            out.append(p)
        return np.array(out, dtype="float32")

    def run(self, imgs):
        boxes = [self.det.largest_face_box(im) for im in imgs]
        faces = [None if b is None else im.crop(b) for im, b in zip(imgs, boxes)]
        has = np.array([f is not None for f in faces])
        crop = [f if f is not None else im for f, im in zip(faces, imgs)]
        r = {"has": has, "full": self.embed(imgs), "face": self.embed(crop)}
        r["box_frac"] = np.array([0 if b is None else (b[3] - b[1]) / im.size[1] for b, im in zip(boxes, imgs)])
        for k in EMO_MODELS:
            t = time.perf_counter()
            r[f"emo_{k}"] = self.emo(k, crop)
            r[f"t_{k}"] = (time.perf_counter() - t) / len(crop)
            r[f"emoflip_{k}"] = self.emo(k, crop, flip=True)
        return r


def main():
    global DATA, W
    import argparse
    ap = argparse.ArgumentParser()
    ap.add_argument("--data", required=True)
    ap.add_argument("--weights", required=True)
    a = ap.parse_args()
    DATA, W = os.path.abspath(a.data), os.path.abspath(a.weights)
    os.makedirs(W, exist_ok=True)
    g, q = load_data()
    ex = Extractor()
    G = [hc.load(f) for f in g["file"]]
    Q = [hc.load(f) for f in q["file"]]
    if not os.path.exists(os.path.join(HERE, "feats_gallery.npz")):
        rg = ex.run(G)
        np.savez(os.path.join(HERE, "feats_gallery.npz"), T1=ex.T1, Tens=ex.Tens, **rg)
        print("gallery done", flush=True)
    for cond in CONDS:
        p = os.path.join(HERE, f"feats_q_{cond}.npz")
        if os.path.exists(p):
            continue
        imgs = [degrade(im, cond, 1000 + i) for i, im in enumerate(Q)]
        rq = ex.run(imgs)
        np.savez(p, **rq)
        print(cond, "done; faces", int(rq["has"].sum()), flush=True)
    g.to_csv(os.path.join(HERE, "gallery_meta.csv"), index=False)
    q.to_csv(os.path.join(HERE, "query_meta.csv"), index=False)
    lum = {c: np.array([float(np.median(np.asarray(degrade(im, c, 1000 + i).convert("L")))) for i, im in enumerate(Q)]) / 255
           for c in ["clean", "dim", "framed", "framed_dim", "blur", "jpeg", "lowres"]}
    np.savez(os.path.join(HERE, "lum.npz"), **lum)


if __name__ == "__main__":
    main()
