import 'dart:typed_data';

import 'package:http/http.dart' as http;

/// A file that could not be sent to or read from Cloudinary, with the message to show.
class CloudinaryException implements Exception {
  CloudinaryException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The ERP's file store on Cloudinary, used the way the ERP's own `CloudinaryStorage` uses
/// it: every file is a "raw" file named `<folder>/<key>` (dots in the key become `_`), and
/// the ERP keeps only the key. The app has no API secret: it uploads through an *unsigned
/// upload preset*, which can add new files but never change or delete existing ones.
class CloudinaryStore {
  CloudinaryStore({required this.cloudName, required this.uploadPreset, this.folder = 'bridgeone', http.Client? client}) : _client = client ?? http.Client();

  /// From env/db.env.json: CLOUDINARY_CLOUD_NAME, CLOUDINARY_UPLOAD_PRESET and CLOUDINARY_FOLDER
  /// (the ERP's folder, "bridgeone" unless the ERP sets another). Null when not set up.
  static CloudinaryStore? fromJson(Map<String, dynamic> json, {http.Client? client}) {
    String text(String k) => (json[k] as String?)?.trim() ?? '';
    final cloud = text('CLOUDINARY_CLOUD_NAME'), preset = text('CLOUDINARY_UPLOAD_PRESET'), folder = text('CLOUDINARY_FOLDER');
    if (cloud.isEmpty || preset.isEmpty) return null;
    return CloudinaryStore(cloudName: cloud, uploadPreset: preset, folder: folder.isEmpty ? 'bridgeone' : folder.replaceAll(RegExp(r'^/+|/+$'), ''), client: client);
  }

  final String cloudName;
  final String uploadPreset;
  final String folder;
  final http.Client _client;

  static final _safeKey = RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9/_.-]*$');

  String publicId(String key) {
    if (!_safeKey.hasMatch(key) || key.contains('..')) throw CloudinaryException('Invalid file name.');
    return '$folder/${key.replaceAll('.', '_')}';
  }

  Uri fileUrl(String key) => Uri.parse('https://res.cloudinary.com/$cloudName/raw/upload/${publicId(key).split('/').map(Uri.encodeComponent).join('/')}');

  /// Uploads [bytes] as the new file [key]; a key is used once (as in the ERP).
  Future<void> put(String key, Uint8List bytes) async {
    final request = http.MultipartRequest('POST', Uri.parse('https://api.cloudinary.com/v1_1/$cloudName/raw/upload'))
      ..fields['upload_preset'] = uploadPreset
      ..fields['public_id'] = publicId(key)
      ..files.add(http.MultipartFile.fromBytes('file', bytes, filename: 'file'));
    final http.Response response;
    try {
      response = await http.Response.fromStream(await _client.send(request).timeout(const Duration(seconds: 60)));
    } catch (_) {
      throw CloudinaryException('Could not upload the photo. Check the internet connection and try again.');
    }
    if (response.statusCode != 200) {
      final message = RegExp(r'"message"\s*:\s*"([^"]*)"').firstMatch(response.body)?.group(1);
      throw CloudinaryException('Could not upload the photo${message == null ? ' (HTTP ${response.statusCode})' : ': $message'}.');
    }
    if (response.body.contains('"existing":true')) throw CloudinaryException('Could not upload the photo: the name is taken. Try again.');
  }

  /// The file [key], or null when Cloudinary has no such file.
  Future<Uint8List?> get(String key) async {
    final http.Response response;
    try {
      response = await _client.get(fileUrl(key)).timeout(const Duration(seconds: 30));
    } catch (_) {
      throw CloudinaryException('Could not download the photo.');
    }
    if (response.statusCode == 404) return null;
    if (response.statusCode != 200) throw CloudinaryException('Could not download the photo (HTTP ${response.statusCode}).');
    return response.bodyBytes;
  }
}
