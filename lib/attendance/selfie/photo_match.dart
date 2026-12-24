import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// A face found in a photo, in the photo's pixels.
class FaceBox {
  const FaceBox(this.left, this.top, this.width, this.height);
  final double left;
  final double top;
  final double width;
  final double height;

  double get right => left + width;

  /// The chin, roughly.
  double get bottom => top + height;
  double get centerX => left + width / 2;
}

/// A rectangle of whole pixels inside an image.
class PixelBox {
  const PixelBox(this.x, this.y, this.width, this.height);
  final int x;
  final int y;
  final int width;
  final int height;

  @override
  bool operator ==(Object other) => other is PixelBox && other.x == x && other.y == y && other.width == width && other.height == height;

  @override
  int get hashCode => Object.hash(x, y, width, height);

  @override
  String toString() => 'PixelBox($x, $y, $width×$height)';
}

/// How far (0–100) the Day Out selfie matches the Day In selfie, for the face and the clothes.
/// A part that could not be measured is null.
class PhotoScores {
  const PhotoScores({this.face, this.outfit});
  final double? face;
  final double? outfit;

  /// Nothing could be measured (no morning photo, or no face found).
  static const none = PhotoScores();
}

/// Rounds to 2 decimals, as rtm_visits keeps the percentages (DECIMAL(5,2)).
double round2(double v) => (v * 100).round() / 100;

/// The overall photo match the ERP's Attendance (Day Wise) judges the day by
/// (attendance.service.ts photoMatch): outfit × w + face × (1 − w), w = [outfitWeightPercent] / 100,
/// rounded to 2 decimals. Null when a part that carries weight was not measured.
double? overallPhotoMatch(double? face, double? outfit, int outfitWeightPercent) {
  final w = outfitWeightPercent / 100;
  if ((w > 0 && outfit == null) || (w < 1 && face == null)) return null;
  return round2((outfit ?? 0) * w + (face ?? 0) * (1 - w));
}

/// Whether there is room for the chest below the face: at least 1.5 face-heights of picture
/// below the chin, so the shirt can be compared.
bool roomForTorso(FaceBox face, int imageHeight) => imageHeight - face.bottom >= 1.5 * face.height;

/// The upper body below the chin: about 2.5 face-widths wide and 2 face-heights tall, centred
/// under the face and clamped to the image. Null when less than half a face-height is left.
PixelBox? torsoBox(FaceBox face, int imageWidth, int imageHeight) {
  final top = face.bottom.round().clamp(0, imageHeight);
  final halfWidth = face.width * 1.25;
  final left = (face.centerX - halfWidth).round().clamp(0, imageWidth);
  final right = (face.centerX + halfWidth).round().clamp(0, imageWidth);
  final bottom = (face.bottom + face.height * 2).round().clamp(0, imageHeight);
  if (bottom - top < face.height * 0.5 || right - left < face.width * 0.5) return null;
  return PixelBox(left, top, right - left, bottom - top);
}

/// The face, a little wider than the detector's box (MobileFaceNet was trained on loose crops),
/// made square and clamped to the image.
PixelBox faceCropBox(FaceBox face, int imageWidth, int imageHeight) {
  final side = math.max(face.width, face.height) * 1.1;
  final cx = face.centerX, cy = face.top + face.height / 2;
  final left = (cx - side / 2).round().clamp(0, imageWidth - 1);
  final top = (cy - side / 2).round().clamp(0, imageHeight - 1);
  final right = (cx + side / 2).round().clamp(left + 1, imageWidth);
  final bottom = (cy + side / 2).round().clamp(top + 1, imageHeight);
  return PixelBox(left, top, right - left, bottom - top);
}

img.Image crop(img.Image image, PixelBox box) => img.copyCrop(image, x: box.x, y: box.y, width: box.width, height: box.height);

/// Hue bins and saturation bins of [hueSatHistogram]; greys get a bin of their own.
const hueBins = 18, satBins = 4;

/// A hue × saturation colour histogram of [image] (normalised to sum 1). Brightness is left
/// out, so the shade of daylight or a tube light matters less than the cloth's colour. Pixels
/// too dark to have a colour are skipped, and greys (white, black, grey cloth: saturation under
/// 0.15) all go to one extra bin, because their hue means nothing.
Float64List hueSatHistogram(img.Image image) {
  final h = Float64List(hueBins * satBins + 1);
  var total = 0.0;
  for (final p in image) {
    final r = p.r / 255, g = p.g / 255, b = p.b / 255;
    final max = math.max(r, math.max(g, b)), min = math.min(r, math.min(g, b));
    if (max < 0.08) continue;
    final s = max == 0 ? 0.0 : (max - min) / max;
    if (s < 0.15) {
      h[hueBins * satBins] += 1;
    } else {
      final d = max - min;
      var hue = max == r ? (g - b) / d % 6 : (max == g ? (b - r) / d + 2 : (r - g) / d + 4);
      if (hue < 0) hue += 6;
      final hb = (hue / 6 * hueBins).floor().clamp(0, hueBins - 1);
      final sb = ((s - 0.15) / 0.85 * satBins).floor().clamp(0, satBins - 1);
      h[hb * satBins + sb] += 1;
    }
    total += 1;
  }
  if (total > 0) {
    for (var i = 0; i < h.length; i++) {
      h[i] /= total;
    }
  }
  return h;
}

/// Bhattacharyya coefficient of two normalised histograms: 1 for the same colours, 0 for none
/// in common.
double bhattacharyya(List<double> a, List<double> b) {
  var sum = 0.0;
  for (var i = 0; i < a.length; i++) {
    sum += math.sqrt(a[i] * b[i]);
  }
  return sum.clamp(0.0, 1.0);
}

/// Cosine similarity of two vectors (−1 … 1); 0 when either is all zeros.
double cosine(List<double> a, List<double> b) {
  var dot = 0.0, na = 0.0, nb = 0.0;
  for (var i = 0; i < a.length; i++) {
    dot += a[i] * b[i];
    na += a[i] * a[i];
    nb += b[i] * b[i];
  }
  return na == 0 || nb == 0 ? 0 : dot / math.sqrt(na * nb);
}

/// [v] from [low] (0 %) to [high] (100 %), linearly, clamped.
double _scale(double v, double low, double high) => ((v - low) / (high - low) * 100).clamp(0.0, 100.0);

/// Calibration of the outfit match. The colour histogram is the main part: the same shirt in
/// two light conditions keeps a Bhattacharyya coefficient around 0.85–0.95, another shirt
/// usually falls to 0.3–0.6. The MobileNetV3 feature vector adds pattern and texture
/// (stripes, checks, prints): the same shirt gives a cosine around 0.8–0.9, another 0.4–0.65.
/// Tune these on real Day In / Day Out photos.
const outfitHistogramLow = 0.45, outfitHistogramHigh = 0.88;
const outfitEmbeddingLow = 0.50, outfitEmbeddingHigh = 0.85;

/// Share of the colour histogram in the outfit match; the rest is the texture embedding.
const outfitHistogramShare = 0.6;

/// The clothes match, 0–100 %: the colour histogram's Bhattacharyya coefficient [histogram]
/// and the feature-vector cosine [embedding], each mapped to 0–100 and blended
/// [outfitHistogramShare] : rest. Without an embedding (model not loaded) the colour alone.
double outfitPercent({required double histogram, double? embedding}) {
  final colour = _scale(histogram, outfitHistogramLow, outfitHistogramHigh);
  if (embedding == null) return round2(colour);
  final texture = _scale(embedding, outfitEmbeddingLow, outfitEmbeddingHigh);
  return round2(colour * outfitHistogramShare + texture * (1 - outfitHistogramShare));
}

/// Calibration of the face match: MobileFaceNet embeddings of one person on one day give a
/// cosine around 0.55–0.9, two different people mostly under 0.3. Tune on real photos.
const faceCosineLow = 0.25, faceCosineHigh = 0.70;

/// The face match, 0–100 %, from the cosine of two MobileFaceNet embeddings.
double facePercent(double faceCosine) => round2(_scale(faceCosine, faceCosineLow, faceCosineHigh));

/// The raw numbers behind a photo match, before they are mapped to percentages: the cosine of
/// the two MobileFaceNet face embeddings, the Bhattacharyya coefficient of the two shirt colour
/// histograms and the cosine of the two MobileNetV3 shirt feature vectors. Null: not measured
/// (no face found, no room for the shirt, or the model could not load).
class PhotoMeasure {
  const PhotoMeasure({this.faceCosine, this.histogram, this.embedding});
  final double? faceCosine;
  final double? histogram;
  final double? embedding;
}

/// [m] as the face and clothes percentages, through [facePercent] and [outfitPercent].
PhotoScores scoresOf(PhotoMeasure m) => PhotoScores(
      face: m.faceCosine == null ? null : facePercent(m.faceCosine!),
      outfit: m.histogram == null ? null : outfitPercent(histogram: m.histogram!, embedding: m.embedding),
    );

/// [image] resized to [size]×[size] as floats, row by row, RGB, each pixel mapped by [norm].
Float32List modelInput(img.Image image, int size, double Function(num v) norm) {
  final resized = img.copyResize(image, width: size, height: size, interpolation: img.Interpolation.linear);
  final out = Float32List(size * size * 3);
  var i = 0;
  for (var y = 0; y < size; y++) {
    for (var x = 0; x < size; x++) {
      final p = resized.getPixel(x, y);
      out[i++] = norm(p.r);
      out[i++] = norm(p.g);
      out[i++] = norm(p.b);
    }
  }
  return out;
}

/// Largest selfie the ERP takes.
const maxSelfieBytes = 5 * 1024 * 1024;

/// The selfie as it is uploaded: turned upright (EXIF), at most 1280 px on its longest side,
/// JPEG, under [maxSelfieBytes]. Null when [raw] is not a picture.
Uint8List? prepareSelfie(Uint8List raw) {
  final decoded = img.decodeImage(raw);
  if (decoded == null) return null;
  var image = img.bakeOrientation(decoded);
  final longest = math.max(image.width, image.height);
  if (longest > 1280) {
    image = image.width >= image.height ? img.copyResize(image, width: 1280) : img.copyResize(image, height: 1280);
  }
  for (final quality in const [85, 75, 65, 50]) {
    final jpeg = img.encodeJpg(image, quality: quality);
    if (jpeg.length <= maxSelfieBytes) return jpeg;
  }
  return null;
}

/// The height of a JPEG in pixels (0 when it cannot be read).
int decodeHeight(Uint8List jpeg) => img.decodeJpg(jpeg)?.height ?? 0;
