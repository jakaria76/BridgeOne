
import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../core/theme.dart';
import '../../widgets/animated_logo.dart';
import 'photo_match.dart';
import 'selfie_matcher.dart';

/// Why a selfie cannot be used, or null when it can: exactly one face, with room below it for
/// the chest (so the shirt can be compared with this morning's).
String? selfieProblem(List<FaceBox> faces, int imageHeight) {
  if (faces.isEmpty) return 'No face found. Show your face and your shirt.';
  if (faces.length > 1) return 'More than one face. Only you should be in the selfie.';
  if (!roomForTorso(faces.single, imageHeight)) return 'Show your face and your shirt: hold the phone further away.';
  return null;
}

/// The selfie taken for Day In or Day Out: JPEG bytes, ready to upload.
typedef TakeSelfie = Future<Uint8List?> Function(BuildContext context, {required bool checkIn});

/// Opens [SelfieCameraScreen]. Camera only: there is no gallery or file picker in this flow.
Future<Uint8List?> takeSelfieWithCamera(BuildContext context, {required bool checkIn}) =>
    Navigator.of(context).push<Uint8List>(MaterialPageRoute(fullscreenDialog: true, builder: (_) => SelfieCameraScreen(checkIn: checkIn)));

/// The front camera with a guide for the face and the upper body. A photo is used only when
/// one face is found with the shirt below it.
class SelfieCameraScreen extends StatefulWidget {
  const SelfieCameraScreen({super.key, required this.checkIn, this.finder});
  final bool checkIn;

  /// Tests give their own; on the phone ML Kit.
  final FaceFinder? finder;

  @override
  State<SelfieCameraScreen> createState() => _SelfieCameraScreenState();
}

class _SelfieCameraScreenState extends State<SelfieCameraScreen> {
  CameraController? _camera;
  late final FaceFinder _finder = widget.finder ?? MlKitFaceFinder();
  String? _error;
  String? _problem;
  Uint8List? _shot;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _open();
  }

  @override
  void dispose() {
    _camera?.dispose();
    final f = _finder;
    if (widget.finder == null && f is MlKitFaceFinder) f.close();
    super.dispose();
  }

  Future<void> _open() async {
    try {
      final cameras = await availableCameras();
      if (cameras.isEmpty) throw CameraException('none', 'No camera');
      final front = cameras.where((c) => c.lensDirection == CameraLensDirection.front).firstOrNull ?? cameras.first;
      final camera = CameraController(front, ResolutionPreset.high, enableAudio: false, imageFormatGroup: ImageFormatGroup.jpeg);
      await camera.initialize();
      if (!mounted) {
        await camera.dispose();
        return;
      }
      setState(() => _camera = camera);
    } on CameraException catch (e) {
      if (mounted) setState(() => _error = e.code == 'CameraAccessDenied' || e.code == 'CameraAccessDeniedWithoutPrompt' ? 'Bridge One needs the camera for the attendance selfie. Allow it in Settings.' : 'Could not open the camera.');
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not open the camera.');
    }
  }

  Future<void> _capture() async {
    final camera = _camera;
    if (camera == null || _busy) return;
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      final file = await camera.takePicture();
      final jpeg = await compute(prepareSelfie, await file.readAsBytes());
      if (jpeg == null) throw Exception('not a picture');
      final faces = await _finder.faces(jpeg);
      final height = await compute(_heightOf, jpeg);
      final problem = selfieProblem(faces, height);
      if (!mounted) return;
      setState(() {
        _problem = problem;
        _shot = problem == null ? jpeg : null;
      });
    } catch (_) {
      if (mounted) setState(() => _problem = 'Could not take the photo. Try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final what = widget.checkIn ? 'Day In' : 'Day Out';
    final shot = _shot;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white, title: Text('Selfie for $what')),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: _error != null
                  ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 16))))
                  : shot != null
                      ? Image.memory(shot, fit: BoxFit.contain)
                      : _camera == null
                          ? const Center(child: LogoLoader())
                          : Stack(
                              fit: StackFit.expand,
                              children: [
                                Center(child: CameraPreview(_camera!)),
                                const IgnorePointer(child: CustomPaint(painter: SelfieGuidePainter())),
                              ],
                            ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
              child: Text(
                _problem ?? (shot != null ? 'Use this photo?' : 'Fit your face in the oval and your shirt in the box below it.'),
                textAlign: TextAlign.center,
                style: TextStyle(color: _problem != null ? const Color(0xFFFCA5A5) : Colors.white, fontSize: 15, fontWeight: FontWeight.w600),
              ),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 4, 20, 8),
              child: Text(
                'Your selfie is saved with your attendance. At Day Out it is compared with your Day In selfie on this phone; the face and clothes measurements are not stored.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white70, fontSize: 12),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
              child: shot != null
                  ? Row(
                      children: [
                        Expanded(child: OutlinedButton(key: const Key('selfie-retake'), style: OutlinedButton.styleFrom(foregroundColor: Colors.white, minimumSize: const Size(0, 52)), onPressed: () => setState(() => _shot = null), child: const Text('Retake'))),
                        const SizedBox(width: 12),
                        Expanded(child: FilledButton(key: const Key('selfie-use'), style: FilledButton.styleFrom(backgroundColor: AppColors.accent, minimumSize: const Size(0, 52)), onPressed: () => Navigator.pop(context, shot), child: const Text('Use photo'))),
                      ],
                    )
                  : SizedBox(
                      width: 76,
                      height: 76,
                      child: FilledButton(
                        key: const Key('selfie-shutter'),
                        style: FilledButton.styleFrom(shape: const CircleBorder(), backgroundColor: Colors.white, foregroundColor: Colors.black, padding: EdgeInsets.zero),
                        onPressed: _camera == null || _busy ? null : _capture,
                        child: _busy ? const SizedBox(width: 30, height: 30, child: LogoLoader(size: 30)) : const Icon(Icons.photo_camera_rounded, size: 32),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

int _heightOf(Uint8List jpeg) => decodeHeight(jpeg);

/// The guide over the preview: an oval for the face in the upper part, and a box for the chest
/// and shirt below it.
class SelfieGuidePainter extends CustomPainter {
  const SelfieGuidePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final line = Paint()
      ..color = Colors.white.withValues(alpha: 0.85)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5;
    final faceW = size.width * 0.38, faceH = faceW * 1.3;
    final face = Rect.fromCenter(center: Offset(size.width / 2, size.height * 0.12 + faceH / 2), width: faceW, height: faceH);
    canvas.drawOval(face, line);
    final torso = Rect.fromLTWH(size.width / 2 - faceW * 1.25, face.bottom + 8, faceW * 2.5, faceH * 1.6);
    canvas.drawRRect(RRect.fromRectAndRadius(torso, const Radius.circular(18)), line..color = Colors.white.withValues(alpha: 0.6));
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
