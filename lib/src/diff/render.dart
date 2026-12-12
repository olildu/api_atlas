import 'dart:convert';

import '../inventory/operation.dart';
import 'diff.dart';

String renderDiffText(InventoryDiff diff) {
  if (diff.isEmpty) return 'No backend calls changed.\n';
  final out = StringBuffer();
  void section(String title, Iterable<String> lines) {
    final list = lines.toList();
    if (list.isEmpty) return;
    out
      ..writeln(title)
      ..writeAll(list.map((l) => '  $l\n'))
      ..writeln();
  }

  section('Added', [for (final o in diff.added) '${_endpoint(o)}  ${o.location}']);
  section('Changed', [for (final (before, after) in diff.changed) '${_change(before, after)}  ${after.location}']);
  section('Removed', [for (final o in diff.removed) '${_endpoint(o)}  was ${o.location}']);
  out.writeln(_summary(diff));
  return out.toString();
}

/// Markdown for a pull-request comment. Empty when nothing changed, so a
/// caller can skip commenting.
String renderDiffMarkdown(InventoryDiff diff) {
  if (diff.isEmpty) return '';
  final out = StringBuffer()
    ..writeln('### Backend calls changed in this PR')
    ..writeln()
    ..writeln(_summary(diff))
    ..writeln()
    ..writeln('| | Call | Where |')
    ..writeln('|---|---|---|');
  for (final o in diff.added) {
    out.writeln('| + | `${_cell(_endpoint(o))}` | `${o.location}` |');
  }
  for (final (before, after) in diff.changed) {
    final call = endpointKey(before) == endpointKey(after) && after.isGraphql
        ? '`${_cell(_endpoint(after))}`: ${_cell(describeDocumentChange(before, after) ?? 'document changed')}'
        : '~~`${_cell(_endpoint(before))}`~~ → `${_cell(_endpoint(after))}`';
    out.writeln('| ~ | $call | `${after.location}` |');
  }
  for (final o in diff.removed) {
    out.writeln('| − | `${_cell(_endpoint(o))}` | was `${o.location}` |');
  }
  return out.toString();
}

String renderDiffJson(InventoryDiff diff) => '${const JsonEncoder.withIndent('  ').convert(diff.toJson())}\n';

String _summary(InventoryDiff diff) => [
  if (diff.added.isNotEmpty) '${diff.added.length} added',
  if (diff.changed.isNotEmpty) '${diff.changed.length} changed',
  if (diff.removed.isNotEmpty) '${diff.removed.length} removed',
].join(' · ');

/// `GET /a -> GET /b`, or for a GraphQL document that changed in place,
/// `QUERY me: +me.email`.
String _change(Operation before, Operation after) {
  if (endpointKey(before) == endpointKey(after) && after.isGraphql) {
    return '${_endpoint(after)}: ${describeDocumentChange(before, after) ?? 'document changed'}';
  }
  return '${_endpoint(before)} -> ${_endpoint(after)}';
}

String _endpoint(Operation o) => '${o.method} ${o.path.isEmpty ? '(unresolved)' : o.target}';

String _cell(String text) => text.replaceAll('|', r'\|').replaceAll('`', "'");
