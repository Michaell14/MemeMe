"""Builds the emotion matcher's on-device model from the pinned weights.

    python convert_model.py --weights WEIGHTS_DIR --out OUT_DIR

Writes to OUT_DIR:
  HSEmotion.mlpackage   HSEmotion enet_b0_8_best_vgaf (ONNX → PyTorch with onnx2torch → Core ML), fp32, input
                        "image" [1, 3, 224, 224] (ImageNet-normalized RGB), output "logits" [1, 8]
  manifest.json         the weights' hash and the tools' versions

The weights are downloaded once into WEIGHTS_DIR and checked against the hash in emotion_common.py.
"""
import argparse
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import emotion_common as ec  # noqa: E402


def convert_hsemotion(weights_dir, out_dir):
    import coremltools as ct
    import onnx
    import onnxruntime as ort
    import torch
    from onnx2torch import convert

    onnx_path = ec.fetch("hsemotion", weights_dir)
    torch_model = convert(onnx.load(onnx_path)).eval()
    sess = ort.InferenceSession(onnx_path, providers=["CPUExecutionProvider"])
    rng = np.random.RandomState(0)
    worst = 0.0
    for _ in range(4):
        x = rng.randn(1, 3, 224, 224).astype(np.float32)
        want = sess.run(None, {sess.get_inputs()[0].name: x})[0]
        with torch.inference_mode():
            got = torch_model(torch.from_numpy(x)).numpy()
        worst = max(worst, float(np.abs(want - got).max()))
    if worst > 1e-3:
        raise SystemExit(f"onnx2torch changed HSEmotion's logits by {worst}")
    print(f"HSEmotion ONNX → PyTorch: max logit difference {worst:.2e}")

    example = torch.randn(1, 3, 224, 224)
    with torch.inference_mode():
        traced = torch.jit.trace(torch_model, example)
        reference = torch_model(example).numpy()
    mlmodel = ct.convert(
        traced,
        inputs=[ct.TensorType(name="image", shape=(1, 3, 224, 224), dtype=np.float32)],
        outputs=[ct.TensorType(name="logits", dtype=np.float32)],
        convert_to="mlprogram",
        # A small model: full precision costs ~16 MB and keeps the 8 probabilities within the parity bound easily.
        compute_precision=ct.precision.FLOAT32,
        minimum_deployment_target=ct.target.macOS14,
    )
    mlmodel.short_description = "HSEmotion EfficientNet-B0 enet_b0_8_best_vgaf (8 AffectNet emotions)"
    path = os.path.join(out_dir, "HSEmotion.mlpackage")
    mlmodel.save(path)
    return path, example.numpy(), reference


def check_on_device(path, x, reference):
    """On macOS, runs the converted model once against the PyTorch output."""
    if sys.platform != "darwin":
        print("HSEmotion: not checked (Core ML predictions need macOS)")
        return
    import coremltools as ct
    got = ct.models.MLModel(path).predict({"image": x})["logits"]
    a, b = got.reshape(-1).astype(np.float64), reference.reshape(-1).astype(np.float64)
    cos = float(a @ b / (np.linalg.norm(a) * np.linalg.norm(b)))
    print(f"HSEmotion: Core ML vs PyTorch cosine {cos:.5f}, max abs {float(np.abs(a - b).max()):.4f}")
    if cos < 0.99:
        raise SystemExit(f"HSEmotion: converted model disagrees with PyTorch (cosine {cos})")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--weights", required=True)
    ap.add_argument("--out", required=True)
    args = ap.parse_args()
    os.makedirs(args.out, exist_ok=True)

    import coremltools
    import torch
    path, x, ref = convert_hsemotion(args.weights, args.out)
    check_on_device(path, x, ref)
    ec.write_json(os.path.join(args.out, "manifest.json"), {
        "hsemotion": ec.WEIGHTS["hsemotion"],
        "coremltools": coremltools.__version__,
        "torch": torch.__version__,
    })
    print("wrote", args.out)


if __name__ == "__main__":
    main()
