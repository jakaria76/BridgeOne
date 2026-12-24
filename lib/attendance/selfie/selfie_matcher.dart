import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import 'package:google_mlkit_pose_detection/google_mlkit_pose_detection.dart';
import 'package:google_mlkit_selfie_segmentation/google_mlkit_selfie_segmentation.dart';
import 'package:image/image.dart' as img;
import 'package:onnxruntime/onnxruntime.dart';
import 'package:path_provider/path_provider.dart';
import 'package:tflite_flutter/tflite_flutter.dart';

import 'photo_match.dart';

/// Finds faces in a JPEG, in its pixels.
abstract class FaceFinder {
  Future<List<FaceBox>> faces(Uint8List jpeg);
}

/// Finds the shoulders (and hips) in a JPEG, to cut the shirt exactly.
abstract class BodyFinder {
  Future<TorsoPose?> torso(Uint8List jpeg);
}

/// Tells the person from the background in a JPEG.
abstract class PersonMasker {
  Future<PersonMask?> mask(Uint8List jpeg);
}

/// Compares the Day Out selfie with the Day In selfie, for the face and the clothes.
abstract class SelfieMatcher {
  Future<PhotoScores> compare(Uint8List morning, Uint8List evening);
}

/// Runs [read] on [jpeg] written to a temporary file (ML Kit reads pictures from files), and
/// deletes the file at once.
Future<T> _withFile<T>(Uint8List jpeg, Future<T> Function(InputImage image) read) async {
  final dir = await getTemporaryDirectory();
  final file = File('${dir.path}/selfie-${DateTime.now().microsecondsSinceEpoch}.jpg');
  await file.writeAsBytes(jpeg, flush: true);
  try {
    return await read(InputImage.fromFilePath(file.path));
  } finally {
    try {
      await file.delete();
    } catch (_) {}
  }
}

/// ML Kit's on-device face detector, with the five landmarks the face is aligned by.
class MlKitFaceFinder implements FaceFinder {
  MlKitFaceFinder();

  final _detector = FaceDetector(options: FaceDetectorOptions(performanceMode: FaceDetectorMode.accurate, enableLandmarks: true, minFaceSize: 0.12));

  @override
  Future<List<FaceBox>> faces(Uint8List jpeg) => _withFile(jpeg, (image) async {
        final found = await _detector.processImage(image);
        return [
          for (final f in found) FaceBox(f.boundingBox.left, f.boundingBox.top, f.boundingBox.width, f.boundingBox.height, landmarks: _landmarks(f)),
        ];
      });

  static FaceLandmarks? _landmarks(Face f) {
    Pt? at(FaceLandmarkType t) {
      final p = f.landmarks[t]?.position;
      return p == null ? null : (p.x.toDouble(), p.y.toDouble());
    }

    final (le, re, nose, lm, rm) = (at(FaceLandmarkType.leftEye), at(FaceLandmarkType.rightEye), at(FaceLandmarkType.noseBase), at(FaceLandmarkType.leftMouth), at(FaceLandmarkType.rightMouth));
    if (le == null || re == null || nose == null || lm == null || rm == null) return null;
    return FaceLandmarks.ordered(eyeA: le, eyeB: re, nose: nose, mouthA: lm, mouthB: rm);
  }

  Future<void> close() => _detector.close();
}

/// ML Kit's pose detection (accurate model): the shoulders, and the hips when they are in the
/// picture. A point the detector is not sure of (likelihood under 0.5) is not used.
class MlKitBodyFinder implements BodyFinder {
  final _detector = PoseDetector(options: PoseDetectorOptions(model: PoseDetectionModel.accurate, mode: PoseDetectionMode.single));

  @override
  Future<TorsoPose?> torso(Uint8List jpeg) async {
    try {
      final poses = await _withFile(jpeg, _detector.processImage);
      if (poses.isEmpty) return null;
      final marks = poses.first.landmarks;
      Pt? at(PoseLandmarkType t) {
        final m = marks[t];
        return m == null || m.likelihood < 0.5 ? null : (m.x, m.y);
      }

      final (ls, rs) = (at(PoseLandmarkType.leftShoulder), at(PoseLandmarkType.rightShoulder));
      if (ls == null || rs == null) return null;
      return TorsoPose.ordered(shoulderA: ls, shoulderB: rs, hipA: at(PoseLandmarkType.leftHip), hipB: at(PoseLandmarkType.rightHip));
    } catch (e) {
      debugPrint('Pose detection failed: $e');
      return null;
    }
  }

  Future<void> close() => _detector.close();
}

/// ML Kit's selfie segmentation: a person / background confidence per pixel, at the photo's size.
class MlKitPersonMasker implements PersonMasker {
  final _segmenter = SelfieSegmenter(mode: SegmenterMode.single);

  @override
  Future<PersonMask?> mask(Uint8List jpeg) async {
    try {
      final m = await _withFile(jpeg, _segmenter.processImage);
      if (m == null) return null;
      return PersonMask(m.width, m.height, Float32List.fromList(m.confidences));
    } catch (e) {
      debugPrint('Selfie segmentation failed: $e');
      return null;
    }
  }

  Future<void> close() => _segmenter.close();
}

/// The two crops a selfie is compared by, and the colour histogram of the clothes.
class _Parts {
  _Parts(this.face, this.torso, this.colours, [this.median]);

  /// The aligned 112 × 112 face or, without landmarks, the loose square crop.
  final img.Image? face;

  /// The upper body with the background painted grey.
  final img.Image? torso;
  final List<Float64List>? colours;
  final (double, double, double)? median;
}

/// Decodes the selfie, aligns the face and cuts the clothes below it (background masked out),
/// and counts the clothes' colours. Pure, so it runs off the UI thread.
_Parts _cut((Uint8List, FaceBox?, PersonMask?, TorsoPose?) job) {
  final (bytes, face, mask, pose) = job;
  final decoded = img.decodeImage(bytes);
  if (decoded == null || face == null) return _Parts(null, null, null);
  final image = img.bakeOrientation(decoded);
  final marks = face.landmarks;
  final faceImage = marks != null ? alignFace(image, marks) : crop(image, faceCropBox(face, image.width, image.height));

  // The shirt from the shoulders when the pose was found, else from the face.
  final torsoAt = (pose == null ? null : torsoFromPose(pose, image.width, image.height, face: face)) ?? torsoBox(face, image.width, image.height);
  if (torsoAt == null) return _Parts(faceImage, null, null);
  final (torso, keep) = clothesOnly(crop(image, torsoAt), torsoAt, mask, image.width, image.height);
  return _Parts(faceImage, torso, clothesColours(torso, keep: keep), medianLab(torso, keep: keep));
}

/// SFace (OpenCV Zoo, Apache-2.0) on ONNX Runtime: a 128-number embedding of an aligned face.
class _SFace {
  _SFace(this._session);

  static const asset = 'assets/models/face_recognition_sface_2021dec.onnx';
  static bool _envReady = false;

  final OrtSession _session;

  static Future<_SFace?> load() async {
    try {
      if (!_envReady) {
        OrtEnv.instance.init();
        _envReady = true;
      }
      final bytes = (await rootBundle.load(asset)).buffer.asUint8List();
      return _SFace(OrtSession.fromBuffer(bytes, OrtSessionOptions()));
    } catch (e) {
      debugPrint('Could not load $asset: $e');
      return null;
    }
  }

  List<double> embed(img.Image face) {
    final aligned = face.width == alignedFaceSize && face.height == alignedFaceSize ? face : img.copyResize(face, width: alignedFaceSize, height: alignedFaceSize);
    final input = OrtValueTensor.createTensorWithDataList(sfaceInput(aligned), [1, 3, alignedFaceSize, alignedFaceSize]);
    final options = OrtRunOptions();
    final outputs = _session.run(options, {_session.inputNames.first: input});
    try {
      final value = outputs.first?.value as List;
      return [for (final v in value.first as List) (v as num).toDouble()];
    } finally {
      input.release();
      options.release();
      for (final o in outputs) {
        o?.release();
      }
    }
  }

  void close() => _session.release();
}

/// The photo match on the phone:
///  - Face: ML Kit finds the face and its eyes, nose and mouth; the face is aligned on them and
///    SFace (99.4 % on LFW) turns it into an embedding; the cosine of the two is the face match.
///  - Clothes: ML Kit's pose detection finds the shoulders (and hips) so the shirt is cut
///    exactly; ML Kit's selfie segmentation removes the background; the shirt is compared by
///    colour (CIE Lab histograms of the whole and of its four quarters) and by texture
///    (MobileNetV3 feature vector).
/// Embeddings stay in memory and are never saved.
class OnDeviceSelfieMatcher implements SelfieMatcher {
  OnDeviceSelfieMatcher({FaceFinder? finder, PersonMasker? masker, BodyFinder? body})
      : _finder = finder ?? MlKitFaceFinder(),
        _masker = masker ?? MlKitPersonMasker(),
        _body = body ?? MlKitBodyFinder();

  final FaceFinder _finder;
  final PersonMasker _masker;
  final BodyFinder _body;
  _SFace? _faceNet;
  bool _faceNetTried = false;
  Interpreter? _features;

  static const featureModel = 'assets/models/mobilenet_v3_small_feature_vector.tflite';

  Future<Interpreter?> _load(String asset) async {
    try {
      return await Interpreter.fromAsset(asset);
    } catch (e) {
      debugPrint('Could not load $asset: $e');
      return null;
    }
  }

  /// The single largest face, or null.
  Future<FaceBox?> _face(Uint8List jpeg) async {
    final all = await _finder.faces(jpeg);
    if (all.isEmpty) return null;
    all.sort((a, b) => (b.width * b.height).compareTo(a.width * a.height));
    return all.first;
  }

  List<double> _run(Interpreter model, Float32List input, int size, int outputs) {
    final output = [List<double>.filled(outputs, 0)];
    model.run(input.reshape([1, size, size, 3]), output);
    return output.first;
  }

  @override
  Future<PhotoScores> compare(Uint8List morning, Uint8List evening) async => scoresOf(await measure(morning, evening));

  /// The raw numbers behind [compare] (face cosine, colour coefficient, texture cosine), for the
  /// calibration screen.
  Future<PhotoMeasure> measure(Uint8List morning, Uint8List evening) async {
    final faces = await Future.wait([_face(morning), _face(evening)]);
    final masks = await Future.wait([_masker.mask(morning), _masker.mask(evening)]);
    final poses = await Future.wait([_body.torso(morning), _body.torso(evening)]);
    final parts = await Future.wait([compute(_cut, (morning, faces[0], masks[0], poses[0])), compute(_cut, (evening, faces[1], masks[1], poses[1]))]);
    final (a, b) = (parts[0], parts[1]);

    double? faceCosine;
    if (a.face != null && b.face != null) {
      if (!_faceNetTried) {
        _faceNetTried = true;
        _faceNet = await _SFace.load();
      }
      final net = _faceNet;
      if (net != null) faceCosine = cosine(net.embed(a.face!), net.embed(b.face!));
    }

    double? histogram, distance, embedding;
    if (a.torso != null && b.torso != null) {
      histogram = colourSimilarity(a.colours!, b.colours!);
      if (a.median != null && b.median != null) distance = labDistance(a.median!, b.median!);
      final net = _features ??= await _load(featureModel);
      if (net != null) {
        double norm(num v) => v / 255;
        embedding = cosine(_run(net, modelInput(a.torso!, 224, norm), 224, 1024), _run(net, modelInput(b.torso!, 224, norm), 224, 1024));
      }
    }
    return PhotoMeasure(faceCosine: faceCosine, histogram: histogram, distance: distance, embedding: embedding);
  }

  void close() {
    _faceNet?.close();
    _features?.close();
    final (f, m, body) = (_finder, _masker, _body);
    if (f is MlKitFaceFinder) f.close();
    if (m is MlKitPersonMasker) m.close();
    if (body is MlKitBodyFinder) body.close();
  }
}
