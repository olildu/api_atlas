import 'dart:math';

import '../inventory/inventory.dart';
import '../inventory/operation.dart';
import 'summary.dart';

/// Plain-text table for terminals. Heuristic operations get a `*` after the
/// path. With [color], methods are coloured and heuristic paths dimmed.
String renderTable(Inventory inventory, {bool color = false}) {
  final rows = [for (final op in inventory.operations) _row(op)];
  final widths = [for (var i = 0; i < 3; i++) rows.fold(0, (w, r) => max(w, r.cells[i].length))];

  final buffer = StringBuffer();
  for (final row in rows) {
    final line = StringBuffer();
    for (var i = 0; i < row.cells.length; i++) {
      final cell = row.cells[i];
      final isLast = i == row.cells.length - 1;
      final text = isLast ? cell : cell.padRight(widths[i]);
      line.write(color ? _paint(i, row, text) : text);
      if (isLast) break;
      line.write('  ');
    }
    buffer.writeln(line);
  }
  if (rows.isNotEmpty) buffer.writeln();
  buffer.writeln(summaryLine(inventory));
  return buffer.toString();
}

typedef _Row = ({Operation op, List<String> cells});

_Row _row(Operation op) {
  final heuristic = op.confidence == Confidence.heuristic;
  final path = op.path.isEmpty ? '(unresolved)' : '${op.baseUrl ?? ''}${op.path}';
  return (op: op, cells: [op.method, heuristic ? '$path *' : path, '${op.location}', ?op.via.firstOrNull]);
}

String _paint(int column, _Row row, String text) {
  final code = switch (column) {
    0 => _methodColor(row.op.method),
    1 when row.op.confidence == Confidence.heuristic => _dim,
    _ => null,
  };
  return code == null ? text : '$code$text$_reset';
}

String? _methodColor(String method) => switch (method) {
  'GET' => _green,
  'POST' || 'PUT' || 'PATCH' => _yellow,
  'DELETE' => _red,
  _ => null,
};

const _green = '\x1B[32m';
const _yellow = '\x1B[33m';
const _red = '\x1B[31m';
const _dim = '\x1B[2m';
const _reset = '\x1B[0m';
