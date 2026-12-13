import 'dart:math';

import 'package:path/path.dart' as p;

import '../inventory/inventory.dart';
import '../inventory/operation.dart';
import 'style.dart';

/// `list` for a person at a terminal: calls grouped by the backend they go
/// to, busiest first, cut to the terminal's width.
///
/// ```
/// my_app  12 calls to 3 backends
///
/// https://api.example.com  8
///   GET     /users/{id}            users_api.dart:12    via ApiClient.get
///   ...
/// ```
String renderListing(Inventory inventory, {Style style = Style.plain}) {
  final groups = <String, List<Operation>>{};
  for (final op in inventory.operations) {
    groups.putIfAbsent(_backend(op), () => []).add(op);
  }
  final order = groups.keys.toList()..sort((a, b) => groups[b]!.length.compareTo(groups[a]!.length));

  final methodWidth = inventory.operations.fold(0, (w, o) => max(w, o.method.length));
  // Room for the location after the method and a 20-column path; the `+N`
  // for repeated calls takes up to three more.
  final locationMax = (style.width - 2 - methodWidth - 2 - 20 - 2 - 3).clamp(16, 44);
  final locations = {for (final op in inventory.operations) op: shortLocation(op.location, max: locationMax)};
  final locationWidth = locations.values.fold(0, (w, l) => max(w, l.length + 3));
  final longestPath = inventory.operations.fold(0, (w, o) => max(w, _shownPath(o).length + 2));
  final pathWidth = min(longestPath, max(20, style.width - 2 - methodWidth - 2 - 2 - locationWidth - 2));

  final out = StringBuffer()
    ..writeln(
      '${style.bold(p.basename(inventory.root))}  ${style.dim('${plural(inventory.operations.length, 'call')} '
      'to ${plural(groups.length, 'backend')}')}',
    );
  for (final backend in order) {
    final rows = _rows(groups[backend]!);
    out
      ..writeln()
      ..writeln('${style.bold(backend)}  ${style.dim('${groups[backend]!.length}')}');
    for (final row in rows) {
      final op = row.first;
      final unresolved = op.confidence == Confidence.heuristic;
      final path = cell(_shownPath(op), pathWidth);
      final where = row.length == 1 ? locations[op]! : '${locations[op]!} +${row.length - 1}';
      final line = StringBuffer('  ')
        ..write(style.method(op.method.padRight(methodWidth)))
        ..write('  ')
        ..write(unresolved ? style.dim(path) : path)
        ..write('  ')
        ..write(style.dim(where.padRight(locationWidth)));
      final used = 2 + methodWidth + 2 + pathWidth + 2 + locationWidth;
      if (op.via.firstOrNull case final via? when style.width - used > 8) {
        line.write(style.dim(fit('  via $via', style.width - used)));
      }
      out.writeln(line.toString().trimRight());
    }
  }

  out.writeln();
  final unresolved = inventory.unresolved.length;
  final seconds = (inventory.stats.elapsed.inMilliseconds / 1000).toStringAsFixed(1);
  out.writeln(style.dim('Scanned ${plural(inventory.stats.files, 'file')} in $seconds s.'));
  if (unresolved > 0) {
    out.writeln(style.dim(fit('? URL known only at runtime ($unresolved). --json shows the code.', style.width)));
  }
  return out.toString();
}

/// The heading a call is listed under: its base URL, `GraphQL` (with the
/// endpoint when known), the SDK it goes through, or a note that the code
/// doesn't say.
String _backend(Operation op) {
  if (sdkClients[op.client] case final sdk?) return sdk;
  if (op.isGraphql) return op.baseUrl == null ? 'GraphQL' : 'GraphQL  ${op.baseUrl}';
  return op.baseUrl ?? 'Base URL set at runtime';
}

String _shownPath(Operation op) {
  final path = op.path.isEmpty ? '(URL known only at runtime)' : op.path;
  return op.confidence == Confidence.heuristic ? '$path ?' : path;
}

/// The calls of one backend as rows: the same call made from several places
/// is one row, resolved calls first, alphabetical regardless of case.
List<List<Operation>> _rows(List<Operation> ops) {
  final byCall = <String, List<Operation>>{};
  for (final op in ops) {
    final key = op.confidence == Confidence.heuristic ? '${op.location}' : op.key;
    byCall.putIfAbsent(key, () => []).add(op);
  }
  int rank(List<Operation> row) => row.first.confidence == Confidence.heuristic ? 1 : 0;
  return byCall.values.toList()..sort((a, b) {
    final byRank = rank(a).compareTo(rank(b));
    if (byRank != 0) return byRank;
    final byPath = a.first.path.toLowerCase().compareTo(b.first.path.toLowerCase());
    return byPath != 0 ? byPath : a.first.method.compareTo(b.first.method);
  });
}
