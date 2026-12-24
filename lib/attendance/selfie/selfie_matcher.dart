import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';
import 'package:tflite_flutter/tflite_flutter.dart';

import 'photo_match.dart';

/// Finds faces in a JPEG, in its pixels.
abstract class FaceFinder {
  Future<List<FaceBox>> faces(Uint8List jpeg);
}

/// Compares the Day Out selfie with the Day In selfie, for the face and the clothes.
abstract class SelfieMatcher {
  Future<PhotoScores> compare(Uint8List morning, Uint8List evening);
}

/// ML Kit's on-device face detector. The JPEG is written to a temporary file, as ML Kit reads
/// pictures from files; it is deleted at once.
class MlKitFaceFinder implements FaceFinder {
  MlKitFaceFinder();

  final _detector = FaceDetector(options: FaceDetectorOptions(performanceMode: FaceDetectorMode.accurate, minFaceSize: 0.12));

  @override
  Future<List<FaceBox>> faces(Uint8List jpeg) async {
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/selfie-${DateTime.now().microsecondsSinceEpoch}.jpg');
    await file.writeAsBytes(jpeg, flush: true);
    try {
      final found = await _detector.processImage(InputImage.fromFilePath(file.path));
      return [for (final f in found) FaceBox(f.boundingBox.left, f.boundingBox.top, f.boundingBox.width, f.boundingBox.height)];
    } finally {
      try {
        await file.delete();
      } catch (_) {}
    }
  }

  Future<void> close() => _detector.close();
}

/// The two crops a selfie is compared by, and the colour histogram of the clothes.
class _Parts {
  _Parts(this.face, this.torso, this.colours);
  final img.Image? face;
  final img.Image? torso;
  final Float64List? colours;
}

/// Decodes the selfie, crops the face and the upper body below it, and counts the clothes'
/// colours. Pure, so it runs off the UI thread.
_Parts _cut((Uint8List, FaceBox?) job) {
  final (bytes, face) = job;
  final decoded = img.decodeImage(bytes);
  if (decoded == null || face == null) return _Parts(null, null, null);
  final image = img.bakeOrientation(decoded);
  final torsoAt = torsoBox(face, image.width, image.height);
  final torso = torsoAt == null ? null : crop(image, torsoAt);
  return _Parts(crop(image, faceCropBox(face, image.width, image.height)), torso, torso == null ? null : hueSatHistogram(torso));
}

/// The photo match on the phone: ML Kit finds the face in both selfies; MobileFaceNet compares
/// the faces; the upper body below the chin is compared by colour (hue × saturation histogram)
/// and by texture (MobileNetV3 feature vector). Embeddings stay in memory and are never saved.
class OnDeviceSelfieMatcher implements SelfieMatcher {
  OnDeviceSelfieMatcher({FaceFinder? finder}) : _finder = finder ?? MlKitFaceFinder();

  final FaceFinder _finder;
  Interpreter? _faceNet;
  Interpreter? _features;

  static const faceModel = 'assets/models/mobilefacenet.tflite';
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
    final parts = await Future.wait([compute(_cut, (morning, faces[0])), compute(_cut, (evening, faces[1]))]);
    final (a, b) = (parts[0], parts[1]);

    double? faceCosine;
    if (a.face != null && b.face != null) {
      final net = _faceNet ??= await _load(faceModel);
      if (net != null) {
        double norm(num v) => (v - 127.5) / 128;
        faceCosine = cosine(_run(net, modelInput(a.face!, 112, norm), 112, 192), _run(net, modelInput(b.face!, 112, norm), 112, 192));
      }
    }

    double? histogram, embedding;
    if (a.torso != null && b.torso != null) {
      histogram = bhattacharyya(a.colours!, b.colours!);
      final net = _features ??= await _load(featureModel);
      if (net != null) {
        double norm(num v) => v / 255;
        embedding = cosine(_run(net, modelInput(a.torso!, 224, norm), 224, 1024), _run(net, modelInput(b.torso!, 224, norm), 224, 1024));
      }
    }
    return PhotoMeasure(faceCosine: faceCosine, histogram: histogram, embedding: embedding);
  }

  void close() {
    _faceNet?.close();
    _features?.close();
  }
}
