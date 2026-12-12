import 'dart:convert';
import 'dart:math';

import 'package:path/path.dart' as p;

import '../flow/call_graph.dart';
import '../flow/facts.dart';
import '../inventory/inventory.dart';
import '../inventory/operation.dart';
import '../out/style.dart';

/// Version of the JSON written by `api_atlas screens --json`.
const screensSchemaVersion = 1;

/// How many calls up from a request the walk to a screen goes.
const screenDepth = 12;

/// The calls each screen leads to.
class ScreensReport {
  const ScreensReport({required this.inventory, required this.screens, required this.unreached});

  final Inventory inventory;

  /// Widgets first, by name, then Blocs no widget was found for.
  final List<Screen> screens;

  /// Calls no widget or Bloc leads to.
  final List<Operation> unreached;
}

/// A widget, or a Bloc no widget was found for, and the calls it leads to.
class Screen {
  Screen({required this.name, required this.kind, required this.file});

  final String name;

  /// [ClassKind.widget] or [ClassKind.bloc]. A `State` is reported as its
  /// widget.
  final ClassKind kind;

  /// Where the class is declared, as operations are located.
  final String file;

  final calls = <ScreenCall>[];
}

class ScreenCall {
  const ScreenCall(this.operation, this.entry);

  final Operation operation;
  final Entry entry;

  /// `initState > OrdersBloc._onLoad`: the screen's member that starts the
  /// call, then each member down to the one sending it.
  List<String> get through => [?entry.member, ...entry.through];
}

/// Groups the calls of [inventory] by the screens that lead to them. The
/// inventory must come from a scan that followed callers.
ScreensReport findScreens(Inventory inventory) {
  final graph = inventory.calls;
  if (graph == null) throw StateError('The scan did not follow callers.');
  final screens = <String, Screen>{};
  final unreached = <Operation>[];
  for (final op in inventory.operations) {
    final entries = graph.entriesOf(op.location, depth: screenDepth);
    if (entries.isEmpty) unreached.add(op);
    for (final entry in entries) {
      final kind = entry.kind == ClassKind.bloc ? ClassKind.bloc : ClassKind.widget;
      final screen = screens.putIfAbsent(
        '${kind.name} ${entry.name}',
        () => Screen(name: entry.name, kind: kind, file: graph.relative(entry.file)),
      );
      screen.calls.add(ScreenCall(op, entry));
    }
  }
  int rank(Screen s) => s.kind == ClassKind.bloc ? 1 : 0;
  final sorted = screens.values.toList()
    ..sort((a, b) {
      // Blocs without a widget last, then the screens that call the most,
      // public widgets before private helpers.
      final byKind = rank(a).compareTo(rank(b));
      if (byKind != 0) return byKind;
      final byCalls = b.calls.length.compareTo(a.calls.length);
      if (byCalls != 0) return byCalls;
      final byPrivacy = a.name.startsWith('_') == b.name.startsWith('_') ? 0 : (a.name.startsWith('_') ? 1 : -1);
      return byPrivacy != 0 ? byPrivacy : a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
  return ScreensReport(inventory: inventory, screens: sorted, unreached: unreached);
}

/// The report for a person: one block per screen.
///
/// ```
/// OrdersScreen  orders/orders_screen.dart  2
///   GET   https://api.example.com/v1/orders  orders/order_repository.dart:18  initState > OrderRepository.all
/// ```
String renderScreens(ScreensReport report, {Style style = Style.plain}) {
  final ops = [
    for (final screen in report.screens)
      for (final call in screen.calls) call.operation,
    ...report.unreached,
  ];
  final methodWidth = ops.fold(0, (w, o) => max(w, o.method.length));
  final locationMax = (style.width - 2 - methodWidth - 2 - 24 - 2).clamp(16, 44);
  final locationWidth = ops.fold(0, (w, o) => max(w, shortLocation(o.location, max: locationMax).length + 3));
  final longestTarget = ops.fold(0, (w, o) => max(w, _target(o).length));
  final targetWidth = min(longestTarget, max(24, style.width - 2 - methodWidth - 2 - 2 - locationWidth - 2));

  String row(Operation op, List<String> through, {int more = 0}) {
    final target = cell(_target(op), targetWidth);
    final line = StringBuffer('  ')
      ..write(style.method(op.method.padRight(methodWidth)))
      ..write('  ')
      ..write(op.confidence == Confidence.heuristic ? style.dim(target) : target)
      ..write('  ')
      ..write(style.dim(_where(op, locationMax, more).padRight(locationWidth)));
    final used = 2 + methodWidth + 2 + targetWidth + 2 + locationWidth;
    if (through.isNotEmpty && style.width - used > 8) {
      line.write(style.dim(fit('  ${through.join(' > ')}', style.width - used)));
    }
    return line.toString().trimRight();
  }

  final widgets = report.screens.where((s) => s.kind != ClassKind.bloc).length;
  final out = StringBuffer()
    ..writeln(
      '${style.bold(p.basename(report.inventory.root))}  '
      '${style.dim('${plural(report.inventory.operations.length, 'call')} · ${plural(widgets, 'screen')}')}',
    );
  for (final screen in report.screens) {
    final note = screen.kind == ClassKind.bloc ? 'Bloc, no widget found' : _shortFile(screen.file);
    out
      ..writeln()
      ..writeln('${style.bold(screen.name)}  ${style.dim('$note  ${screen.calls.length}')}');
    // The same call from several places in one screen is one row.
    final seen = <String, int>{};
    final rows = <ScreenCall>[];
    for (final call in screen.calls) {
      final key = call.operation.confidence == Confidence.heuristic
          ? '${call.operation.location}'
          : '${call.operation.method} ${_target(call.operation)}';
      if (seen.containsKey(key)) {
        seen[key] = seen[key]! + 1;
      } else {
        seen[key] = 0;
        rows.add(call);
      }
    }
    for (final call in rows) {
      final key = call.operation.confidence == Confidence.heuristic
          ? '${call.operation.location}'
          : '${call.operation.method} ${_target(call.operation)}';
      out.writeln(row(call.operation, call.through, more: seen[key]!));
    }
  }
  if (report.unreached.isNotEmpty) {
    out
      ..writeln()
      ..writeln('${style.bold('No screen found')}  ${style.dim('${report.unreached.length}')}');
    for (final op in report.unreached) {
      out.writeln(row(op, [?op.enclosing]));
    }
  }
  out.writeln();
  final seconds = (report.inventory.stats.elapsed.inMilliseconds / 1000).toStringAsFixed(1);
  out.writeln(style.dim('Scanned ${plural(report.inventory.stats.files, 'file')} in $seconds s.'));
  return out.toString();
}

String renderScreensJson(ScreensReport report) =>
    '${const JsonEncoder.withIndent('  ').convert({
      'schema': screensSchemaVersion,
      'root': report.inventory.root,
      'screens': [
        for (final screen in report.screens) {
            'name': screen.name,
            'kind': screen.kind.name,
            'file': screen.file,
            'calls': [
              for (final call in screen.calls) {...call.operation.toJson(), 'through': call.through},
            ],
          },
      ],
      'unreached': [for (final op in report.unreached) op.toJson()],
    })}\n';

String _target(Operation op) {
  final target = op.path.isEmpty ? '(URL known only at runtime)' : op.target;
  return op.confidence == Confidence.heuristic ? '$target ?' : target;
}

String _shortFile(String file) => switch (file) {
  _ when file.startsWith('lib/') => file.substring(4),
  _ when file.startsWith('package:') => file.substring('package:'.length),
  _ => file,
};

String _where(Operation op, int max, int more) {
  final location = shortLocation(op.location, max: max);
  return more == 0 ? location : '$location +$more';
}
