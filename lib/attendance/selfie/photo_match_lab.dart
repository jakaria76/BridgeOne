import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../core/theme.dart';
import '../../widgets/animated_logo.dart';
import 'photo_match.dart';
import 'selfie_camera.dart';
import 'selfie_matcher.dart';

/// Measures two photos, as a Day In and a Day Out selfie.
typedef MeasurePhotos = Future<PhotoMeasure> Function(Uint8List first, Uint8List second);

/// A hidden screen to tune the photo match in the field (debug builds and the master login only).
///
/// Take two selfies with the same camera as Day In / Day Out and see the raw numbers (face cosine,
/// colour coefficient, texture cosine) next to the percentages they map to. The same person in
/// the same shirt should land well above the minimum (70 %), another shirt well below. The
/// mappings and their constants live in photo_match.dart (facePercent, outfitPercent).
class PhotoMatchLab extends StatefulWidget {
  const PhotoMatchLab({super.key, this.take, this.measure, this.outfitWeightPercent = defaultOutfitWeightPercent, this.minPercent});

  /// Takes a photo; the front camera unless a test gives its own.
  final TakeSelfie? take;

  /// Measures the two photos; the phone's own models unless a test gives its own.
  final MeasurePhotos? measure;

  /// The clothes' weight in the overall match, as in the SR Attendance Config.
  final int outfitWeightPercent;

  /// The config's photo match minimum, when there is one.
  final int? minPercent;

  static Future<void> open(BuildContext context, {int outfitWeightPercent = defaultOutfitWeightPercent, int? minPercent}) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => PhotoMatchLab(outfitWeightPercent: outfitWeightPercent, minPercent: minPercent)));

  @override
  State<PhotoMatchLab> createState() => _PhotoMatchLabState();
}

class _PhotoMatchLabState extends State<PhotoMatchLab> {
  final _photos = <Uint8List?>[null, null];
  PhotoMeasure? _measure;
  bool _busy = false;
  String? _error;
  OnDeviceSelfieMatcher? _own;

  MeasurePhotos get _measurer => widget.measure ?? (_own ??= OnDeviceSelfieMatcher()).measure;

  @override
  void dispose() {
    _own?.close();
    super.dispose();
  }

  Future<void> _take(int i) async {
    final photo = await (widget.take ?? takeSelfieWithCamera)(context, checkIn: i == 0);
    if (photo == null || !mounted) return;
    setState(() {
      _photos[i] = photo;
      _measure = null;
      _error = null;
    });
    if (_photos.every((p) => p != null)) await _compare();
  }

  Future<void> _compare() async {
    setState(() => _busy = true);
    try {
      final m = await _measurer(_photos[0]!, _photos[1]!);
      if (mounted) setState(() => _measure = m);
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not measure: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = _measure;
    final scores = m == null ? null : scoresOf(m);
    final overall = scores == null ? null : overallPhotoMatch(scores.face, scores.outfit, widget.outfitWeightPercent);
    final min = widget.minPercent ?? 70;
    return Scaffold(
      appBar: AppBar(title: const Text('Photo match test')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Text('Take two selfies, like a Day In and a Day Out. Nothing is saved.', style: TextStyle(color: AppColors.inkMuted)),
          const SizedBox(height: 16),
          Row(children: [
            for (final i in [0, 1]) ...[
              if (i == 1) const SizedBox(width: 12),
              Expanded(child: _slot(i)),
            ],
          ]),
          const SizedBox(height: 20),
          if (_busy) const Center(child: LogoLoader()),
          if (_error != null) Text(_error!, style: const TextStyle(color: AppColors.danger)),
          if (m != null && scores != null) ...[
            _row('Face cosine', _raw(m.faceCosine), 'Face', _pc(scores.face)),
            _row('Colour coefficient', _raw(m.histogram), '', ''),
            _row('Colour distance (ΔE)', m.distance == null ? '—' : m.distance!.toStringAsFixed(1), '', ''),
            _row('Texture cosine', _raw(m.embedding), 'Clothes', _pc(scores.outfit)),
            const Divider(height: 28),
            Row(children: [
              Expanded(child: Text('Overall (clothes ${widget.outfitWeightPercent} %)', style: const TextStyle(fontWeight: FontWeight.w700))),
              Text(
                overall == null ? 'Not checked' : '${_pc(overall)}  ${overall >= min ? '≥' : '<'} $min %',
                key: const Key('lab-overall'),
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: overall != null && overall >= min ? AppColors.success : AppColors.danger),
              ),
            ]),
            const SizedBox(height: 20),
            const Text(
              'Mapping now: face cosine $faceCosineLow → 0 %, $faceCosineHigh → 100 %. '
              'Colour $outfitHistogramLow → 0 %, $outfitHistogramHigh → 100 %, averaged with ΔE $outfitDistanceOther → 0 %, $outfitDistanceSame → 100 %; '
              'texture $outfitEmbeddingLow → 0 %, $outfitEmbeddingHigh → 100 %; '
              'clothes = colour × $outfitHistogramShare + texture × rest.',
              style: TextStyle(fontSize: 12.5, color: AppColors.inkMuted),
            ),
          ],
        ],
      ),
    );
  }

  Widget _slot(int i) {
    final photo = _photos[i];
    return OutlinedButton(
      key: Key('lab-photo-$i'),
      onPressed: _busy ? null : () => _take(i),
      style: OutlinedButton.styleFrom(padding: const EdgeInsets.all(8), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
      child: Column(children: [
        AspectRatio(
          aspectRatio: 3 / 4,
          child: photo == null
              ? const Icon(Icons.photo_camera_front_rounded, size: 40)
              : ClipRRect(borderRadius: BorderRadius.circular(10), child: Image.memory(photo, fit: BoxFit.cover, errorBuilder: (_, _, _) => const Icon(Icons.image_not_supported_outlined))),
        ),
        const SizedBox(height: 6),
        Text(i == 0 ? 'Photo 1 (Day In)' : 'Photo 2 (Day Out)', maxLines: 1, overflow: TextOverflow.ellipsis),
      ]),
    );
  }

  Widget _row(String rawLabel, String raw, String label, String pct) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(children: [
          Expanded(child: Text(rawLabel)),
          SizedBox(width: 70, child: Text(raw, textAlign: TextAlign.right, style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()]))),
          const SizedBox(width: 16),
          SizedBox(width: 64, child: Text(label, style: const TextStyle(color: AppColors.inkMuted))),
          SizedBox(width: 72, child: Text(pct, textAlign: TextAlign.right, style: const TextStyle(fontWeight: FontWeight.w700))),
        ]),
      );

  static String _raw(double? v) => v == null ? '—' : v.toStringAsFixed(3);
  static String _pc(double? v) => v == null ? '—' : '${v.toStringAsFixed(2)} %';
}
