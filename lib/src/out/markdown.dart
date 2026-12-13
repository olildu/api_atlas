import 'dart:math';

import 'package:path/path.dart' as p;

import '../inventory/inventory.dart';
import '../inventory/operation.dart';
import 'summary.dart';

/// Markdown for PR descriptions and docs. Heuristic operations are listed
/// apart, with the source that builds their URL.
String renderMarkdown(Inventory inventory) {
  final buffer = StringBuffer()
    ..writeln('# API calls in ${p.basename(inventory.root)}')
    ..writeln()
    ..writeln(summaryLine(inventory));

  final resolved = [
    for (final op in inventory.operations)
      if (op.confidence != Confidence.heuristic) op,
  ];
  if (resolved.isNotEmpty) {
    buffer
      ..writeln()
      ..writeln('| Method | Path | Where | Via |')
      ..writeln('| --- | --- | --- | --- |');
    for (final op in resolved) {
      _writeRow(buffer, [
        op.method,
        _code(op.isSdk ? op.target : op.path),
        _code('${op.location}'),
        _code(op.via.firstOrNull),
      ]);
    }
  }

  final unresolved = inventory.unresolved.toList();
  if (unresolved.isNotEmpty) {
    buffer
      ..writeln()
      ..writeln('## Could not resolve')
      ..writeln()
      ..writeln('| Method | Where | Expression |')
      ..writeln('| --- | --- | --- |');
    for (final op in unresolved) {
      _writeRow(buffer, [op.method, _code('${op.location}'), _code(op.expression ?? op.path)]);
    }
  }
  return buffer.toString();
}

void _writeRow(StringBuffer buffer, List<String> cells) => buffer.writeln('| ${cells.map(_escape).join(' | ')} |');

String _escape(String cell) => cell.replaceAll('|', r'\|');

String _code(String? text) {
  if (text == null || text.isEmpty) return '';
  final flat = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  final longestRun = RegExp('`+').allMatches(flat).fold(0, (n, m) => max(n, m.group(0)!.length));
  final fence = '`' * (longestRun + 1);
  final pad = flat.startsWith('`') || flat.endsWith('`') ? ' ' : '';
  return '$fence$pad$flat$pad$fence';
}
