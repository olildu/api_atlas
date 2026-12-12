import 'dart:convert';

import '../inventory/operation.dart';
import '../out/style.dart';
import 'diff.dart';

String renderDiffText(InventoryDiff diff, {Style style = Style.plain}) {
  if (diff.isEmpty) return 'No backend calls changed.\n';
  final out = StringBuffer();
  void section(String title, String Function(String) paint, Iterable<(String, String)> lines) {
    final list = lines.toList();
    if (list.isEmpty) return;
    out.writeln(paint(style.bold(title)));
    for (final (call, where) in list) {
      out.writeln('  $call  ${style.dim(where)}');
    }
    out.writeln();
  }

  section('Added', style.green, [for (final o in diff.added) (_endpoint(o, style), '${o.location}')]);
  section('Changed', style.yellow, [
    for (final (before, after) in diff.changed) (_change(before, after, style), '${after.location}'),
  ]);
  section('Removed', style.red, [for (final o in diff.removed) (_endpoint(o, style), 'was ${o.location}')]);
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
String _change(Operation before, Operation after, [Style style = Style.plain]) {
  if (endpointKey(before) == endpointKey(after) && after.isGraphql) {
    return '${_endpoint(after, style)}: ${describeDocumentChange(before, after) ?? 'document changed'}';
  }
  return '${_endpoint(before, style)} -> ${_endpoint(after, style)}';
}

String _endpoint(Operation o, [Style style = Style.plain]) =>
    '${style.method(o.method)} ${o.path.isEmpty ? '(unresolved)' : o.target}';

String _cell(String text) => text.replaceAll('|', r'\|').replaceAll('`', "'");
