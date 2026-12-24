import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// A point in a photo's pixels.
typedef Pt = (double, double);

/// A face found in a photo, in the photo's pixels, with its five landmarks when the detector
/// gave them: in [FaceLandmarks] order.
class FaceBox {
  const FaceBox(this.left, this.top, this.width, this.height, {this.landmarks});
  final double left;
  final double top;
  final double width;
  final double height;

  /// Eyes, nose and mouth corners ([FaceLandmarks]); null when not all five were found.
  final FaceLandmarks? landmarks;

  double get right => left + width;

  /// The chin, roughly.
  double get bottom => top + height;
  double get centerX => left + width / 2;
}

/// The five points a face is aligned by, as the picture shows them (not the person's left and
/// right): the eye on the picture's left, the other eye, the nose tip, the mouth corner on the
/// picture's left, the other mouth corner.
class FaceLandmarks {
  const FaceLandmarks(this.leftEye, this.rightEye, this.nose, this.leftMouth, this.rightMouth);

  /// From the detector's points in any left/right convention: eyes and mouth corners are put
  /// in picture order by their x.
  factory FaceLandmarks.ordered({required Pt eyeA, required Pt eyeB, required Pt nose, required Pt mouthA, required Pt mouthB}) {
    final (le, re) = eyeA.$1 <= eyeB.$1 ? (eyeA, eyeB) : (eyeB, eyeA);
    final (lm, rm) = mouthA.$1 <= mouthB.$1 ? (mouthA, mouthB) : (mouthB, mouthA);
    return FaceLandmarks(le, re, nose, lm, rm);
  }

  final Pt leftEye;
  final Pt rightEye;
  final Pt nose;
  final Pt leftMouth;
  final Pt rightMouth;

  List<Pt> get points => [leftEye, rightEye, nose, leftMouth, rightMouth];
}

/// Where the five landmarks sit in the 112 × 112 aligned face SFace (and ArcFace) was trained on.
const alignedFaceSize = 112;
const List<Pt> faceTemplate = [(38.2946, 51.6963), (73.5318, 51.5014), (56.0252, 71.7366), (41.5493, 92.3655), (70.7299, 92.2041)];

/// The similarity transform (rotation, uniform scale, shift) that best maps [src] onto [dst]
/// in the least-squares sense: x' = a·x − b·y + tx, y' = b·x + a·y + ty. Returns (a, b, tx, ty).
(double, double, double, double) similarityTransform(List<Pt> src, List<Pt> dst) {
  final n = src.length;
  var sx = 0.0, sy = 0.0, dx = 0.0, dy = 0.0;
  for (var i = 0; i < n; i++) {
    sx += src[i].$1;
    sy += src[i].$2;
    dx += dst[i].$1;
    dy += dst[i].$2;
  }
  sx /= n;
  sy /= n;
  dx /= n;
  dy /= n;
  var norm = 0.0, pa = 0.0, pb = 0.0;
  for (var i = 0; i < n; i++) {
    final px = src[i].$1 - sx, py = src[i].$2 - sy, qx = dst[i].$1 - dx, qy = dst[i].$2 - dy;
    norm += px * px + py * py;
    pa += px * qx + py * qy;
    pb += px * qy - py * qx;
  }
  if (norm == 0) return (1, 0, dx - sx, dy - sy);
  final a = pa / norm, b = pb / norm;
  return (a, b, dx - (a * sx - b * sy), dy - (b * sx + a * sy));
}

/// The face turned upright and scaled so its eyes, nose and mouth land on [faceTemplate]: a
/// 112 × 112 picture, as SFace expects. Pixels outside the photo are black.
img.Image alignFace(img.Image image, FaceLandmarks marks) {
  final (a, b, tx, ty) = similarityTransform(marks.points, faceTemplate);
  // Inverse of [[a, −b], [b, a]] is [[a, b], [−b, a]] / (a² + b²).
  final det = a * a + b * b;
  final out = img.Image(width: alignedFaceSize, height: alignedFaceSize);
  for (var v = 0; v < alignedFaceSize; v++) {
    for (var u = 0; u < alignedFaceSize; u++) {
      final x = u - tx, y = v - ty;
      final srcX = (a * x + b * y) / det, srcY = (-b * x + a * y) / det;
      if (srcX < 0 || srcY < 0 || srcX > image.width - 1 || srcY > image.height - 1) continue;
      final p = image.getPixelInterpolate(srcX, srcY, interpolation: img.Interpolation.linear);
      out.setPixelRgb(u, v, p.r, p.g, p.b);
    }
  }
  return out;
}

/// SFace's input: the 112 × 112 aligned face as 1 × 3 × 112 × 112 floats, RGB planes, raw
/// 0–255 values (as OpenCV's FaceRecognizerSF feeds it).
Float32List sfaceInput(img.Image aligned) {
  const n = alignedFaceSize * alignedFaceSize;
  final out = Float32List(3 * n);
  var i = 0;
  for (var y = 0; y < alignedFaceSize; y++) {
    for (var x = 0; x < alignedFaceSize; x++) {
      final p = aligned.getPixel(x, y);
      out[i] = p.r.toDouble();
      out[n + i] = p.g.toDouble();
      out[2 * n + i] = p.b.toDouble();
      i++;
    }
  }
  return out;
}

/// Which pixels of a photo are the person (not the background), from a selfie segmenter: a
/// confidence 0–1 per pixel, row by row, at the photo's size.
class PersonMask {
  const PersonMask(this.width, this.height, this.confidences);
  final int width;
  final int height;
  final Float32List confidences;

  bool isPerson(int x, int y) => x >= 0 && y >= 0 && x < width && y < height && confidences[y * width + x] >= 0.5;
}

/// Share of the person in [box] below which the mask is not trusted (and the whole box is used).
const minPersonShare = 0.3;

/// [torso] (cut from the photo at [box]) with the background painted mid-grey, so only the
/// clothes count; and the matching pixel filter for [clothesColours]. Without a usable [mask]
/// (none, another size, or too little person in the box) the crop as it is and no filter.
(img.Image, bool Function(int x, int y)?) clothesOnly(img.Image torso, PixelBox box, PersonMask? mask, int imageWidth, int imageHeight) {
  if (mask == null || mask.width != imageWidth || mask.height != imageHeight) return (torso, null);
  var person = 0;
  for (var y = 0; y < box.height; y++) {
    for (var x = 0; x < box.width; x++) {
      if (mask.isPerson(box.x + x, box.y + y)) person++;
    }
  }
  if (person < box.width * box.height * minPersonShare) return (torso, null);
  bool keep(int x, int y) => mask.isPerson(box.x + x, box.y + y);
  final out = img.Image.from(torso);
  for (var y = 0; y < out.height; y++) {
    for (var x = 0; x < out.width; x++) {
      if (!keep(x, y)) out.setPixelRgb(x, y, 128, 128, 128);
    }
  }
  return (out, keep);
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

/// The body (clothes) share of the overall photo match when the SR Attendance Config sets none:
/// face 60 %, body 40 %.
const defaultOutfitWeightPercent = 40;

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

/// The shoulders (and hips, when the photo shows them) from a pose detector, as the picture
/// shows them: [leftShoulder] is the one on the picture's left.
class TorsoPose {
  const TorsoPose(this.leftShoulder, this.rightShoulder, {this.leftHip, this.rightHip});

  /// From the detector's points in any left/right convention, put in picture order by x.
  factory TorsoPose.ordered({required Pt shoulderA, required Pt shoulderB, Pt? hipA, Pt? hipB}) {
    final (ls, rs) = shoulderA.$1 <= shoulderB.$1 ? (shoulderA, shoulderB) : (shoulderB, shoulderA);
    if (hipA == null || hipB == null) return TorsoPose(ls, rs);
    final (lh, rh) = hipA.$1 <= hipB.$1 ? (hipA, hipB) : (hipB, hipA);
    return TorsoPose(ls, rs, leftHip: lh, rightHip: rh);
  }

  final Pt leftShoulder;
  final Pt rightShoulder;
  final Pt? leftHip;
  final Pt? rightHip;
}

/// The shirt itself from the pose: between the shoulders (an eighth of the shoulder width in
/// from each, to leave out the arms), from a little below the shoulder line, or below the chin
/// when that is lower, down to the hips or, when they are out of the picture, 1.1 shoulder
/// widths down. Clamped to the image. Null when the shoulders are too close to measure or too
/// little shirt is left.
PixelBox? torsoFromPose(TorsoPose pose, int imageWidth, int imageHeight, {FaceBox? face}) {
  final ls = pose.leftShoulder, rs = pose.rightShoulder;
  final sw = rs.$1 - ls.$1;
  if (sw < 40) return null;
  final shoulderY = math.max(ls.$2, rs.$2);
  var top = shoulderY + sw * 0.12;
  if (face != null) top = math.max(top, face.bottom + face.height * 0.1);
  final lh = pose.leftHip, rh = pose.rightHip;
  final bottom = lh != null && rh != null ? (lh.$2 + rh.$2) / 2 : shoulderY + sw * 1.1;
  final left = (ls.$1 + sw / 8).round().clamp(0, imageWidth);
  final right = (rs.$1 - sw / 8).round().clamp(0, imageWidth);
  final t = top.round().clamp(0, imageHeight), b = bottom.round().clamp(0, imageHeight);
  if (right - left < sw * 0.3 || b - t < sw * 0.25) return null;
  return PixelBox(left, t, right - left, b - t);
}

/// The face, a little wider than the detector's box, made square and clamped to the image: the
/// fallback when the detector gave no landmarks to align by.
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

/// Bins of [labHistogram]: lightness L, and the two light-normalised colour axes of
/// [clothLab] (green ↔ red, blue ↔ yellow).
const labLBins = 3, labABins = 7, labBBins = 7;

/// The colour range the colour bins cover; stronger colours go to the outermost bins.
const labABRange = 60.0;

/// sRGB (0–255) to CIE Lab (D65): L 0–100, a and b roughly −100…100.
(double, double, double) rgbToLab(num r8, num g8, num b8) {
  double lin(num v) {
    final c = v / 255;
    return c <= 0.04045 ? c / 12.92 : math.pow((c + 0.055) / 1.055, 2.4).toDouble();
  }

  final r = lin(r8), g = lin(g8), b = lin(b8);
  final x = (0.4124 * r + 0.3576 * g + 0.1805 * b) / 0.95047;
  final y = 0.2126 * r + 0.7152 * g + 0.0722 * b;
  final z = (0.0193 * r + 0.1192 * g + 0.9505 * b) / 1.08883;
  double f(double t) => t > 0.008856 ? math.pow(t, 1 / 3).toDouble() : 7.787 * t + 16 / 116;
  final fx = f(x), fy = f(y), fz = f(z);
  return (116 * fy - 16, 500 * (fx - fy), 200 * (fy - fz));
}

/// A pixel's colour as the clothes are compared: CIE Lab lightness L, and a and b scaled by
/// 50 / (L + 10). In weaker light the same cloth loses lightness and, in Lab, colour strength
/// in proportion; the scaling undoes that, so a blue shirt in the morning sun and under the
/// office tube light keeps (nearly) the same colour numbers, while a black t-shirt stays near 0.
(double, double, double) clothLab(num r, num g, num b) {
  final (l, a, bb) = rgbToLab(r, g, b);
  final k = 50 / (l + 10);
  return (l, a * k, bb * k);
}

/// [v] on bins whose centres are evenly spread from [low] to [high]: the two nearest bins and
/// the share of the upper one (a value between two centres is split between them, so a small
/// change of light does not jump it to another bin).
(int, int, double) _softBin(double v, double low, double high, int bins) {
  final pos = ((v - low) / (high - low) * (bins - 1)).clamp(0.0, (bins - 1).toDouble());
  final lo = pos.floor(), hi = math.min(lo + 1, bins - 1);
  return (lo, hi, pos - lo);
}

/// A colour histogram of [image] in [clothLab] colours (normalised to sum 1), soft-binned on
/// L, a and b. Lab measures colour the way the eye does: a dark navy shirt keeps its blue
/// (b below 0) while a black t-shirt has none, and a washed-out light denim is far from both
/// in L. L has only three bins and the colour axes are light-normalised, so the morning light
/// and the office tube light matter less than the cloth's colour. [keep] limits it to some
/// pixels (the person, not the background).
Float64List labHistogram(img.Image image, {bool Function(int x, int y)? keep}) {
  final h = Float64List(labLBins * labABins * labBBins);
  var total = 0.0;
  for (final p in image) {
    if (keep != null && !keep(p.x, p.y)) continue;
    final (l, a, b) = clothLab(p.r, p.g, p.b);
    final (l0, l1, wl) = _softBin(l, 0, 100, labLBins);
    final (a0, a1, wa) = _softBin(a, -labABRange, labABRange, labABins);
    final (b0, b1, wb) = _softBin(b, -labABRange, labABRange, labBBins);
    for (final (li, lw) in [(l0, 1 - wl), (l1, wl)]) {
      for (final (ai, aw) in [(a0, 1 - wa), (a1, wa)]) {
        for (final (bi, bw) in [(b0, 1 - wb), (b1, wb)]) {
          final w = lw * aw * bw;
          if (w > 0) h[(li * labABins + ai) * labBBins + bi] += w;
        }
      }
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

/// The clothes' colours: the whole upper body, then its four quarters (top left, top right,
/// bottom left, bottom right), so an open jacket over another shirt, or a print on one side,
/// counts too. A quarter with no person in it is an empty (all-zero) histogram.
List<Float64List> clothesColours(img.Image torso, {bool Function(int x, int y)? keep}) {
  final w = torso.width, h = torso.height, hw = w ~/ 2, hh = h ~/ 2;
  Float64List part(int x0, int y0, int x1, int y1) => labHistogram(
        img.copyCrop(torso, x: x0, y: y0, width: math.max(1, x1 - x0), height: math.max(1, y1 - y0)),
        keep: keep == null ? null : (x, y) => keep(x0 + x, y0 + y),
      );
  return [labHistogram(torso, keep: keep), part(0, 0, hw, hh), part(hw, 0, w, hh), part(0, hh, hw, h), part(hw, hh, w, h)];
}

/// The clothes' typical colour: the median L, a and b ([clothLab]) of [image]'s pixels
/// ([keep] only).
/// Null when no pixel is kept.
(double, double, double)? medianLab(img.Image image, {bool Function(int x, int y)? keep}) {
  final ls = <double>[], as = <double>[], bs = <double>[];
  for (final p in image) {
    if (keep != null && !keep(p.x, p.y)) continue;
    final (l, a, b) = clothLab(p.r, p.g, p.b);
    ls.add(l);
    as.add(a);
    bs.add(b);
  }
  if (ls.isEmpty) return null;
  double mid(List<double> v) => (v..sort())[v.length ~/ 2];
  return (mid(ls), mid(as), mid(bs));
}

/// How far apart two [clothLab] colours are (a ΔE) with the lightness difference quartered, as
/// morning and evening light change lightness more than colour.
double labDistance((double, double, double) x, (double, double, double) y) {
  final dl = (x.$1 - y.$1) / 4, da = x.$2 - y.$2, db = x.$3 - y.$3;
  return math.sqrt(dl * dl + da * da + db * db);
}

/// How alike two [clothesColours] are, 0–1: half the whole upper body, half the average of the
/// quarters that have the person in both photos.
double colourSimilarity(List<Float64List> a, List<Float64List> b) {
  final whole = bhattacharyya(a[0], b[0]);
  var sum = 0.0, n = 0;
  for (var i = 1; i < math.min(a.length, b.length); i++) {
    if (a[i].every((v) => v == 0) || b[i].every((v) => v == 0)) continue;
    sum += bhattacharyya(a[i], b[i]);
    n++;
  }
  return n == 0 ? whole : (whole + sum / n) / 2;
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

/// Calibration of the outfit match, measured on real Day In / Day Out selfies (2026-12-24,
/// torso from the pose's shoulders, colours in lighting-normalised [clothLab]):
///  - colour histograms ([colourSimilarity] of two [clothesColours]): the same clothes
///    0.98–0.99; a black t-shirt against a brown jacket 0.87–0.90; against a denim shirt
///    0.70–0.83. So 0.85 maps to 0 % and 0.97 to 100 %.
///  - colour distance ([labDistance] of the two [medianLab]s): the same clothes 0.9–1.9; black
///    against brown 4.7–6.6; against denim 10–12. One colour lit half as bright moves about
///    3–4. So 7 maps to 0 % and 2.5 to 100 %.
/// The colour part is the average of the two. The MobileNetV3 texture cosine (stripes,
/// checks, prints): the same shirt around 0.8–0.9, another 0.4–0.65.
///
/// The scales are wide and linear on purpose: the percentage says how much is alike, so a
/// small change (other light, a fold, a button open) lowers it a little and never drops it to
/// 0; only clearly different clothes come out low. Identical is 100 %: histogram 1.0, colour
/// distance 0, texture cosine 1.0; histogram 0.5, distance 20 or cosine 0.3 is 0 %.
/// Tune on real photos with the Photo match test screen.
const outfitHistogramLow = 0.5, outfitHistogramHigh = 1.0;
const outfitDistanceSame = 0.0, outfitDistanceOther = 20.0;
const outfitEmbeddingLow = 0.3, outfitEmbeddingHigh = 1.0;

/// Share of the colour histogram in the outfit match; the rest is the texture embedding.
const outfitHistogramShare = 0.6;

/// The clothes match, 0–100 %: the colour similarity [histogram] and, when given, the colour
/// [distance] (their average is the colour part), and the feature-vector cosine [embedding],
/// each mapped to 0–100 and blended [outfitHistogramShare] : rest. Without an embedding (model
/// not loaded) the colour alone.
double outfitPercent({required double histogram, double? distance, double? embedding}) {
  final byHistogram = _scale(histogram, outfitHistogramLow, outfitHistogramHigh);
  final colour = distance == null ? byHistogram : (byHistogram + _scale(-distance, -outfitDistanceOther, -outfitDistanceSame)) / 2;
  if (embedding == null) return round2(colour);
  final texture = _scale(embedding, outfitEmbeddingLow, outfitEmbeddingHigh);
  return round2(colour * outfitHistogramShare + texture * (1 - outfitHistogramShare));
}

/// Calibration of the face match, for SFace on aligned faces. OpenCV's threshold for "the same
/// person" is a cosine of 0.363; the same person on one day usually gives 0.5–0.8, two
/// different people mostly under 0.2. So 0.20 maps to 0 % and 0.55 to 100 % (0.363 ≈ 47 %).
/// Tune on real photos with the Photo match test screen.
const faceCosineLow = 0.20, faceCosineHigh = 0.55;

/// The face match, 0–100 %, from the cosine of two SFace embeddings.
double facePercent(double faceCosine) => round2(_scale(faceCosine, faceCosineLow, faceCosineHigh));

/// The raw numbers behind a photo match, before they are mapped to percentages: the cosine of
/// the two SFace face embeddings, the Bhattacharyya coefficient of the two shirt colour
/// histograms and the cosine of the two MobileNetV3 shirt feature vectors. Null: not measured
/// (no face found, no room for the shirt, or the model could not load).
class PhotoMeasure {
  const PhotoMeasure({this.faceCosine, this.histogram, this.distance, this.embedding});
  final double? faceCosine;
  final double? histogram;

  /// [labDistance] of the two shirts' [medianLab] colours.
  final double? distance;
  final double? embedding;
}

/// [m] as the face and clothes percentages, through [facePercent] and [outfitPercent].
PhotoScores scoresOf(PhotoMeasure m) => PhotoScores(
      face: m.faceCosine == null ? null : facePercent(m.faceCosine!),
      outfit: m.histogram == null ? null : outfitPercent(histogram: m.histogram!, distance: m.distance, embedding: m.embedding),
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
