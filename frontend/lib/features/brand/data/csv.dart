/// CSV with quoting, and protection against spreadsheet formula injection.
String toCsv(List<Map<String, dynamic>> rows) {
  final keys = <String>{for (final r in rows) ...r.keys}.toList();
  String cell(Object? v) {
    var t = v?.toString() ?? '';
    if (v is! num && t.startsWith(RegExp(r'[=+\-@\t\r]'))) t = "'$t";
    return '"${t.replaceAll('"', '""')}"';
  }

  return [
    keys.map(cell).join(','),
    for (final r in rows) keys.map((k) => cell(r[k])).join(','),
  ].join('\r\n');
}
