# Third-party model

MemeMe's emotion matcher (`Sources/MemeMeCore/EmotionMatcher.swift`) runs one model on the Mac. `scripts/build-emotion-model.sh` downloads its weights at build time, pinned by SHA-256 in `scripts/emotion/emotion_common.py`, and converts them to Core ML. The weights are never committed, but release builds ship the converted model inside `MemeMe.app`.

| Model | Weights | Code license | Weights and training data |
|---|---|---|---|
| HSEmotion EfficientNet-B0, 8 emotions | `enet_b0_8_best_vgaf.onnx` ([face-emotion-recognition](https://github.com/av-savchenko/face-emotion-recognition/tree/main/models/affectnet_emotions)) | Apache-2.0 ([LICENSE](https://github.com/av-savchenko/face-emotion-recognition/blob/main/LICENSE)) | **Research only.** Trained on AffectNet, whose license allows non-commercial research use only. The checkpoint was chosen on VGAF (EmotiW), which is also an academic dataset. Fine for the class demo. Don't ship it in a public or commercial release without replacing it or getting permission. |

The benchmark's Python reference also uses OpenCV's res10 SSD face detector (`scripts/emotion/`, BSD/Apache-licensed OpenCV samples). The app doesn't ship it; it uses Apple Vision instead.
