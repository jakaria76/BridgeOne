// The project's .env (git ignores it; .env.example has the names), for the tools on this PC.
import 'dart:io';

/// The values in .env: KEY=value lines, the value optionally in single or double quotes.
/// Lines starting with # are skipped.
Map<String, String> readEnv([String path = '.env']) {
  final file = File(path);
  if (!file.existsSync()) {
    stderr.writeln('$path is missing: copy .env.example to .env and fill in DATABASE_URL.');
    exit(1);
  }
  final values = <String, String>{};
  for (final line in file.readAsLinesSync()) {
    final m = RegExp(r'''^\s*([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*?)\s*$''').firstMatch(line);
    if (m == null || line.trimLeft().startsWith('#')) continue;
    var v = m[2]!;
    if (v.length >= 2 && (v[0] == "'" || v[0] == '"') && v[v.length - 1] == v[0]) v = v.substring(1, v.length - 1);
    values[m[1]!] = v;
  }
  return values;
}

/// The ERP's database link from .env.
String databaseUrl() {
  final url = readEnv()['DATABASE_URL'] ?? '';
  if (url.isEmpty) {
    stderr.writeln('DATABASE_URL is empty in .env.');
    exit(1);
  }
  return url;
}
