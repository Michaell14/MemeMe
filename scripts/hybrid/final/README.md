# Final report experiments (Iterations 4–6)

The numbers and figures in `docs/report/MemeMe_Final_Report_Group50.pdf`, Iterations 4–6. They build on the benchmark in `scripts/hybrid` (Iteration 1) and use the same data, weights and reference math (`hybrid_common.py`).

From the repository root, with Python 3.10–3.12 and `pip install -r scripts/hybrid/requirements.txt matplotlib`:

```sh
python scripts/hybrid/fetch_benchmark_data.py --out data          # 209 memes + 225 faces, downloaded
python scripts/hybrid/final/feats.py --data data --weights weights  # ~30 min on 4 CPU cores; caches features here
python scripts/hybrid/final/final_results.py                       # writes results.json, prints every table
python scripts/hybrid/final/charts.py                              # writes the report's fig_*.svg
```

| File | What it does |
|---|---|
| `feats.py` | Extracts CLIP B/32 (full image and face crop), five HSEmotion models (plus mirrored faces) and zero-shot scores for the gallery and for each query condition: clean, blur, low-res, JPEG, dim light, webcam frame, frame + dim, and the low-light fix. |
| `lib.py` | Scoring (the midterm hybrid and every variant tried) and the metrics: match@5, macro match@5, bootstrap and paired-bootstrap 95% intervals. |
| `final_results.py` | Iteration 4 (scoring and model variants, oracle error analysis, confusion), Iteration 5 (suggested words), Iteration 6 (conditions and fixes). |
| `results.json` | The committed output that the report quotes. |

Every choice is tuned on the dev split (112 faces) and reported on the test split (113 faces), the same split as Iteration 1. The feature caches (`*.npz`) and the downloaded data and weights are not committed. HSEmotion weights are for research use only (see `LICENSES.md`).
