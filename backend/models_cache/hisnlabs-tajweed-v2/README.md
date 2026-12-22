# HisnLabs Tajweed v2 (int8)

The second recogniser behind `backend/app/second_listener.py`. Unmodified files
from https://huggingface.co/Hisnlabs/tajweed-v2, revision
`b3b0503d32b4d9a8a0447880b4564fd3e9d69c15`, Apache-2.0 (see `LICENSE`):

| File | From | SHA-256 |
|---|---|---|
| `model-int8.onnx` | `onnx/model-int8.onnx` | `79cca1a2fc7ef81e325a3071a5f26cfec69203ef2c63177549065cdc1022c373` |
| `config.json` | `config.json` | `f1351c5753a77061eb1788b0e4e8863a6e197f0a56ace0adffd2cae6db43f369` |

It was trained on professional recitations and on RetaSy learners' recordings,
using another model's transcripts and not RetaSy's right/wrong labels.
