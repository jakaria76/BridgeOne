import 'dart:convert';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../core/theme.dart';
import '../rtm/order_summary.dart' show shareFile;

/// A table to send as Excel (CSV) or PDF. Numbers stay numbers in the CSV.
class ExportTable {
  const ExportTable({required this.title, required this.headers, required this.rows, required this.file});
  final String title;
  final List<String> headers;
  final List<List<Object?>> rows;

  /// The file's name without its extension.
  final String file;

  String get csv {
    String cell(Object? v) {
      final s = '${v ?? ''}';
      return s.contains(RegExp('[,"\r\n]')) ? '"${s.replaceAll('"', '""')}"' : s;
    }

    return [headers, ...rows].map((r) => r.map(cell).join(',')).join('\r\n');
  }
}

/// Rows a PDF holds; a longer table is sent as Excel.
const pdfRowLimit = 2000;

/// The built-in PDF font has Latin letters only.
String _latin(String s) => String.fromCharCodes([
      for (final r in s.replaceAll('৳', 'Tk').replaceAll(RegExp('[–—−]'), '-').replaceAll('›', '>').runes) r < 256 ? r : 0x3F,
    ]);

String _cell(Object? v) {
  if (v is! num) return _latin('${v ?? ''}');
  if (v is int) return '$v';
  final [whole, part] = v.abs().toStringAsFixed(3).split('.');
  final grouped = whole.replaceAllMapped(RegExp(r'\B(?=(\d{3})+$)'), (_) => ',');
  return '${v < 0 ? '-' : ''}$grouped.${part.endsWith('0') ? part.substring(0, 2) : part}';
}

Future<Uint8List> exportPdf(ExportTable t) async {
  final doc = pw.Document(title: _latin(t.title), author: 'Bridge One');
  final wide = t.headers.length;
  final size = wide > 13 ? 5.0 : (wide > 9 ? 6.0 : 7.5);
  final numeric = {for (var c = 0; c < wide; c++) if (t.rows.any((r) => c < r.length && r[c] is num)) c};
  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4.landscape,
      margin: const pw.EdgeInsets.all(20),
      maxPages: 400,
      header: (c) => c.pageNumber == 1 ? pw.Padding(padding: const pw.EdgeInsets.only(bottom: 10), child: pw.Text(_latin(t.title), style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold))) : pw.SizedBox(),
      footer: (c) => pw.Align(alignment: pw.Alignment.centerRight, child: pw.Text('Page ${c.pageNumber} of ${c.pagesCount}', style: const pw.TextStyle(fontSize: 7))),
      build: (_) => [
        pw.TableHelper.fromTextArray(
          headers: t.headers.map(_latin).toList(),
          data: [for (final r in t.rows) r.map(_cell).toList()],
          headerStyle: pw.TextStyle(fontSize: size, fontWeight: pw.FontWeight.bold),
          cellStyle: pw.TextStyle(fontSize: size),
          headerDecoration: const pw.BoxDecoration(color: PdfColors.grey200),
          border: pw.TableBorder.all(color: PdfColors.grey400, width: 0.4),
          cellPadding: const pw.EdgeInsets.symmetric(horizontal: 3, vertical: 2),
          cellAlignments: {for (final c in numeric) c: pw.Alignment.centerRight},
        ),
      ],
    ),
  );
  return doc.save();
}

/// The Excel and PDF buttons of a report's page head.
class ExportMenu extends StatefulWidget {
  const ExportMenu({super.key, required this.table});

  /// The table on screen; null while there is none.
  final ExportTable? Function() table;

  @override
  State<ExportMenu> createState() => _ExportMenuState();
}

class _ExportMenuState extends State<ExportMenu> {
  var _busy = false;

  Future<void> _send(bool pdf) async {
    final messenger = ScaffoldMessenger.of(context);
    void say(String text) => messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
    final t = widget.table();
    if (t == null || _busy) return;
    if (pdf && t.rows.length > pdfRowLimit) return say('A PDF holds $pdfRowLimit rows; this report has ${t.rows.length}. Use Excel, or a shorter period.');
    setState(() => _busy = true);
    try {
      if (pdf) {
        await shareFile(await Isolate.run(() => exportPdf(t)), '${t.file}.pdf', 'application/pdf');
      } else {
        // With a byte order mark Excel reads it as UTF-8.
        await shareFile(Uint8List.fromList([0xEF, 0xBB, 0xBF, ...utf8.encode(t.csv)]), '${t.file}.csv', 'text/csv');
      }
    } catch (_) {
      say('The file could not be made. Try again.');
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) => PopupMenuButton<bool>(
        tooltip: 'Excel or PDF',
        enabled: !_busy,
        icon: Icon(Icons.ios_share_rounded, color: _busy ? AppColors.inkMuted : AppColors.ink),
        onSelected: _send,
        itemBuilder: (_) => const [
          PopupMenuItem(value: false, child: ListTile(leading: Icon(Icons.table_chart_outlined), title: Text('Excel (CSV)'))),
          PopupMenuItem(value: true, child: ListTile(leading: Icon(Icons.picture_as_pdf_outlined), title: Text('PDF'))),
        ],
      );
}
