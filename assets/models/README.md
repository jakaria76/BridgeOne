# On-device models for the Day Out photo match

| File | What | Input → output | Source | Licence |
|---|---|---|---|---|
| `mobilefacenet.tflite` | MobileFaceNet face embedding | 1×112×112×3 float (pixel − 127.5) / 128 → 1×192 | github.com/MCarlomagno/FaceRecognitionAuth `assets/mobilefacenet.tflite` (converted from sirius-ai/MobileFaceNet_TF) | BSD-3-Clause (repo), Apache-2.0 (original) |
| `mobilenet_v3_small_feature_vector.tflite` | MobileNetV3-Small 1.0 224 ImageNet feature vector | 1×224×224×3 float in [0, 1] → 1×1024 | tfhub.dev/google/lite-model/imagenet/mobilenet_v3_small_100_224/feature_vector/5/metadata/1 | Apache-2.0 |

Embeddings are computed in memory only and never stored or sent; only the photos are uploaded.
