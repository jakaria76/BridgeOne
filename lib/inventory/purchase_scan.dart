import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image_picker/image_picker.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:path_provider/path_provider.dart';
import 'package:printing/printing.dart';

import 'inventory_widgets.dart';
import 'purchases_api.dart';

/// A word of a document and where it stands (y runs down the page).
class ScanWord {
  const ScanWord(this.text, {required this.left, required this.top, required this.right, required this.bottom});
  final String text;
  final double left, top, right, bottom;
  double get middle => (top + bottom) / 2;
  double get height => bottom - top;
}

class ScanPage {
  const ScanPage(this.words, {this.barcodes = const []});
  final List<ScanWord> words;

  /// Barcodes and QR codes seen on it.
  final List<String> barcodes;

  /// Its lines of text. A word joins the line whose last word stands beside it, so a page
  /// photographed a little tilted still reads line by line.
  List<String> get lines {
    final rows = <List<ScanWord>>[];
    for (final w in [...words]..sort((a, b) => a.left.compareTo(b.left))) {
      List<ScanWord>? best;
      var gap = double.infinity;
      for (final r in rows) {
        final last = r.last;
        final off = (last.middle - w.middle).abs();
        if (off < 0.5 * math.max(1, math.min(last.height, w.height)) && last.right <= w.left + w.height * 0.5 && off < gap) {
          best = r;
          gap = off;
        }
      }
      best == null ? rows.add([w]) : best.add(w);
    }
    rows.sort((a, b) => a.first.middle.compareTo(b.first.middle));
    return [for (final r in rows) r.map((w) => w.text).join(' ')];
  }
}

/// A line read from a document: the item it names, or null when none (or more than one) fits.
/// One added by hand is [ScannedLine.of] its line.
class ScannedLine {
  ScannedLine({required this.text, required this.qty, required this.cost, required this.sure, this.line});
  ScannedLine.of(PurchaseLine this.line) : text = '', qty = 1, cost = null, sure = true;

  /// As it was read.
  final String text;

  /// What the document says; [cost] is null when it names no price.
  final double qty;
  final double? cost;

  /// The quantity is certain: quantity × price makes the amount on the line.
  bool sure;
  PurchaseLine? line;

  void match(PurchaseItem item) => line = PurchaseLine(item: item, cases: qty, caseCost: cost ?? item.cost);
}

final _number = RegExp(r'^(?:৳|tk\.?|bdt|\$)?(\d{1,3}(?:,\d{2,3})+(?:\.\d+)?|\d+(?:\.\d+)?)(?:/-|/=)?([a-z]{1,6}\.?)?$', caseSensitive: false);
const _units = {'kg', 'kgs', 'g', 'gm', 'gms', 'pcs', 'pc', 'nos', 'no', 'ctn', 'ctns', 'carton', 'bag', 'bags', 'ltr', 'l', 'ml', 'roll', 'rolls', 'box', 'boxes', 'set', 'sets', 'pkt', 'dz', 'jar', 'drum', 'case', 'mtr', 'm', 'unit', 'units', 'ea', 'bdt', 'tk', 'taka'};

/// Words of a document's heading and foot, which are no items.
final _notItem = RegExp(r'\b(sub ?total|grand|total|vat|tax|discount|paid|due|balance|invoice|challan|bill|date|phone|mobile|tel|email|bin|tin|page|address|road|house|amount|signature|words|bank|account|a/c)\b', caseSensitive: false);

List<String> _wordsOf(String text) => [for (final m in RegExp(r'\d+(?:\.\d+)?|[a-z]+').allMatches(text.toLowerCase())) m.group(0)!];
bool _isNumber(String w) => w.codeUnitAt(0) < 58;

/// The same word, one letter misread allowed in a long one.
bool _same(String a, String b) {
  if (a == b) return true;
  if (_isNumber(a) || _isNumber(b) || math.min(a.length, b.length) < 5 || (a.length - b.length).abs() > 1) return false;
  var i = 0;
  while (i < a.length && i < b.length && a[i] == b[i]) {
    i++;
  }
  if (a.length == b.length) return a.substring(i + 1) == b.substring(i + 1);
  return a.length > b.length ? a.substring(i + 1) == b.substring(i) : a.substring(i) == b.substring(i + 1);
}

/// Finds [items] in the lines of scanned documents, by code or barcode first and else by name.
class PurchaseMatcher {
  PurchaseMatcher(this.items) {
    for (final i in items) {
      for (final c in {PurchaseItem.plain(i.code), PurchaseItem.plain(i.barcode)}) {
        if (c.length >= 4) (_codes[c] ??= {}).add(i);
      }
      _names[i] = _wordsOf(i.name);
    }
  }
  final List<PurchaseItem> items;
  final _codes = <String, Set<PurchaseItem>>{};
  final _names = <PurchaseItem, List<String>>{};

  PurchaseItem? _byCode(String code) {
    final found = _codes[PurchaseItem.plain(code)];
    return found?.length == 1 ? found!.single : null;
  }

  List<ScannedLine> read(List<ScanPage> pages) {
    final out = <ScannedLine>[];
    for (final p in pages) {
      final here = [for (final l in p.lines) ?_line(l)];
      out.addAll(here);
      final seen = PurchaseItem.plain(p.lines.join());
      for (final code in p.barcodes) {
        final item = _byCode(code);
        // A line of text already gave it.
        if (item != null ? here.any((l) => l.line?.item.id == item.id) : PurchaseItem.plain(code).isEmpty || seen.contains(PurchaseItem.plain(code))) continue;
        final l = ScannedLine(text: code, qty: 1, cost: null, sure: false);
        if (item != null) l.match(item);
        out.add(l);
      }
    }
    return out;
  }

  ScannedLine? _line(String text) {
    final tokens = text.split(RegExp(r'[\s|]+')).where((t) => t.isNotEmpty).toList();
    // Its code may be split in two or three ("CFF- 00005").
    PurchaseItem? item;
    var from = 0, to = 0;
    for (var size = 3; size >= 1 && item == null; size--) {
      for (var i = 0; i + size <= tokens.length; i++) {
        item = _byCode(tokens.sublist(i, i + size).join());
        if (item != null) {
          from = i;
          to = i + size;
          break;
        }
      }
    }
    final rest = item == null ? tokens : [...tokens.sublist(0, from), ...tokens.sublist(to)];
    if (item == null && _notItem.hasMatch(text)) return null;
    item ??= _byName(text);

    final n = _numbers(rest, item);
    if (item == null) {
      final named = _wordsOf(text).where((w) => !_isNumber(w) && w.length >= 3 && !_units.contains(w)).isNotEmpty;
      if (!named || !(n.certain || n.count >= 2)) return null;
    }
    final line = ScannedLine(text: text, qty: n.qty, cost: n.cost, sure: n.certain);
    if (item != null) line.match(item);
    return line;
  }

  PurchaseItem? _byName(String text) {
    final row = _wordsOf(text);
    final letters = [for (final w in row) if (!_isNumber(w) && w.length > 1 && !_units.contains(w)) w];
    if (letters.isEmpty) return null;
    PurchaseItem? best;
    var score = 0.0, second = 0.0;
    for (final i in items) {
      final name = _names[i]!;
      // Every figure of the name must be there: "250 ML" is not "500 ML".
      if (name.any((w) => _isNumber(w) && !row.contains(w))) continue;
      final own = [for (final w in name) if (!_isNumber(w) && w.length > 1 && !_units.contains(w)) w];
      if (own.isEmpty) continue;
      final left = [...letters];
      var shared = 0, all = 0;
      for (final w in own) {
        all += w.length;
        final at = left.indexWhere((x) => _same(w, x));
        if (at >= 0) {
          shared += w.length;
          left.removeAt(at);
        }
      }
      // A name with more figures in it says more than the same name with fewer.
      final s = 2 * shared / (all + letters.fold(0, (t, w) => t + w.length)) + 0.04 * name.where(_isNumber).length;
      if (s > score) {
        second = score;
        score = s;
        best = i;
      } else if (s > second) {
        second = s;
      }
    }
    return score >= 0.75 && score - second >= 0.03 ? best : null;
  }

  /// The quantity and price among [tokens]: the pair whose product is also there, else the
  /// number that stands by a unit, else the only number.
  static ({double qty, double? cost, bool certain, int count}) _numbers(List<String> tokens, PurchaseItem? item) {
    final ofName = item == null ? <String>[] : _wordsOf(item.name).where(_isNumber).toList();
    final own = {if (item != null) item.uom.toLowerCase()};
    final found = <({double value, bool unit})>[];
    var lettersSeen = false;
    for (final (i, t) in tokens.indexed) {
      final m = _number.firstMatch(t);
      if (m == null) {
        lettersSeen = lettersSeen || RegExp('[A-Za-z]{2}').hasMatch(t);
        // "25gm", "1x24": figures of the name.
        for (final w in _wordsOf(t).where(_isNumber)) {
          ofName.remove(w);
        }
        continue;
      }
      final digits = m.group(1)!.replaceAll(',', '');
      final suffix = (m.group(2) ?? '').toLowerCase().replaceAll('.', '');
      final next = i + 1 < tokens.length ? tokens[i + 1].toLowerCase().replaceAll('.', '') : '';
      if (next == '%' || t.endsWith('%')) continue;
      // The serial number of the line.
      if (!lettersSeen && i == 0 && !digits.contains('.') && tokens.length > 2) continue;
      if (ofName.remove(digits)) continue;
      bool isUnit(String u) => u.isNotEmpty && (_units.contains(u) || own.contains(u)) && !const {'bdt', 'tk', 'taka'}.contains(u);
      final value = double.tryParse(digits) ?? 0;
      if (value > 0) found.add((value: value, unit: isUnit(suffix) || (suffix.isEmpty && isUnit(next))));
    }
    for (var a = 0; a < found.length; a++) {
      for (var b = a + 1; b < found.length; b++) {
        for (var c = b + 1; c < found.length; c++) {
          final x = found[a], y = found[b], total = found[c].value;
          if ((x.value * y.value - total).abs() > math.max(0.011, total * 0.0005)) continue;
          final swap = y.unit && !x.unit;
          return (qty: round3Of(swap ? y.value : x.value), cost: swap ? x.value : y.value, certain: true, count: found.length);
        }
      }
    }
    final qty = found.where((f) => f.unit).firstOrNull ?? (found.length == 1 ? found.single : null);
    return (qty: round3Of(qty?.value ?? 1), cost: null, certain: false, count: found.length);
  }

  static double round3Of(double v) => (v * 1000).roundToDouble() / 1000;
}

// ── Reading a photo or a PDF on the phone ────────────────────────────────────

/// Lets a photo or a PDF be chosen and reads it; null when nothing was chosen. Nothing leaves
/// the phone.
typedef PurchaseReader = Future<List<ScanPage>?> Function(BuildContext context, {required bool pdf, required VoidCallback onReading});

Future<List<ScanPage>?> readPurchaseDocument(BuildContext context, {required bool pdf, required VoidCallback onReading}) async {
  if (pdf) {
    final file = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: const ['pdf']);
    if (file == null) return null;
    onReading();
    return readPurchasePdf(await file.xFile.readAsBytes());
  }
  final from = await pickInventory<ImageSource>(context, 'Photo', [
    (value: ImageSource.camera, title: 'Take Photo', subtitle: 'Of the invoice, challan or barcodes', search: ''),
    (value: ImageSource.gallery, title: 'Choose Photo', subtitle: null, search: ''),
  ]);
  if (from?.value == null) return null;
  final shot = await ImagePicker().pickImage(source: from!.value!, maxWidth: 3000, maxHeight: 3000, imageQuality: 92);
  if (shot == null) return null;
  onReading();
  return [await readPurchaseImage(shot.path)];
}

/// The words and barcodes of a picture.
Future<ScanPage> readPurchaseImage(String path) async {
  final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
  final words = <ScanWord>[];
  try {
    final text = await recognizer.processImage(InputImage.fromFilePath(path));
    for (final b in text.blocks) {
      for (final l in b.lines) {
        for (final e in l.elements) {
          final r = e.boundingBox;
          words.add(ScanWord(e.text, left: r.left, top: r.top, right: r.right, bottom: r.bottom));
        }
      }
    }
  } finally {
    await recognizer.close();
  }
  final codes = <String>[];
  final scanner = MobileScannerController(autoStart: false);
  try {
    final found = await scanner.analyzeImage(path);
    codes.addAll([for (final b in found?.barcodes ?? const <Barcode>[]) if ((b.rawValue ?? '').trim().isNotEmpty) b.rawValue!.trim()]);
  } catch (_) {
    // Not every phone reads barcodes from a photo; its text still counts.
  } finally {
    await scanner.dispose();
  }
  return ScanPage(words, barcodes: codes);
}

const _maxPages = 20;

/// The pages of a PDF, each read from its picture, so a scan reads as well as a typed one.
Future<List<ScanPage>> readPurchasePdf(Uint8List bytes) async {
  final out = <ScanPage>[];
  final dir = await getTemporaryDirectory();
  try {
    await for (final page in Printing.raster(bytes, dpi: 200)) {
      if (out.length == _maxPages) throw SalesException('A PDF may have at most $_maxPages pages.');
      final file = File('${dir.path}/purchase-scan-${out.length}.png');
      try {
        await file.writeAsBytes(await flattenOnWhite(await page.toPng()));
        out.add(await readPurchaseImage(file.path));
      } finally {
        if (file.existsSync()) await file.delete();
      }
    }
  } on SalesException {
    rethrow;
  } catch (_) {
    // The renderer reports what went wrong as plain text.
    throw SalesException('This PDF cannot be read. Check that it opens and has no password.');
  }
  if (out.isEmpty) throw SalesException('This PDF cannot be read. Check that it opens and has no password.');
  return out;
}

/// A PDF page has no background of its own; black text on nothing cannot be read.
Future<Uint8List> flattenOnWhite(Uint8List png) async {
  final codec = await ui.instantiateImageCodec(png);
  final page = (await codec.getNextFrame()).image;
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder)
    ..drawColor(Colors.white, BlendMode.src)
    ..drawImage(page, Offset.zero, Paint());
  final picture = recorder.endRecording();
  final flat = await picture.toImage(page.width, page.height);
  try {
    return (await flat.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
  } finally {
    flat.dispose();
    picture.dispose();
    page.dispose();
    codec.dispose();
  }
}
