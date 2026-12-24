# On-device models for the Day Out photo match

| File | What | Input → output | Source | Licence |
|---|---|---|---|---|
| `face_recognition_sface_2021dec.onnx` | SFace face embedding (MobileFaceNet trained with the SFace loss; 99.40 % on LFW). Run with ONNX Runtime. | 1×3×112×112 float, RGB planes, raw 0–255, face **aligned** on 5 landmarks to the ArcFace template → 1×128 | github.com/opencv/opencv_zoo `models/face_recognition_sface` | Apache-2.0 (`LICENSE-sface.txt`) |
| `mobilenet_v3_small_feature_vector.tflite` | MobileNetV3-Small 1.0 224 ImageNet feature vector (clothes texture) | 1×224×224×3 float in [0, 1] → 1×1024 | tfhub.dev/google/lite-model/imagenet/mobilenet_v3_small_100_224/feature_vector/5/metadata/1 | Apache-2.0 |

Also used, from Google ML Kit (bundled by their Flutter plugins): face detection with landmarks
(eyes, nose, mouth corners, to align the face) and selfie segmentation (to remove the background
around the clothes).

Embeddings are computed in memory only and never stored or sent; only the photos are uploaded.
