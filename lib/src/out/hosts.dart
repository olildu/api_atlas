import 'dart:math';

import '../inventory/inventory.dart';
import '../inventory/operation.dart';

/// One line per host the app calls, busiest first. Calls without a known base
/// URL go to whatever backend the app is configured with at runtime, and are
/// grouped as `(relative)`.
String renderHosts(Inventory inventory) {
  final byHost = <String, List<Operation>>{};
  for (final operation in inventory.operations) {
    byHost.putIfAbsent(_host(operation), () => []).add(operation);
  }
  final hosts = byHost.keys.toList()..sort((a, b) => byHost[b]!.length.compareTo(byHost[a]!.length));
  final width = hosts.fold(0, (w, h) => max(w, h.length));

  final out = StringBuffer();
  for (final host in hosts) {
    final calls = byHost[host]!;
    final methods = {for (final o in calls) o.method}.toList()..sort();
    out.writeln(
      '${host.padRight(width)}  ${'${calls.length}'.padLeft(4)} ${calls.length == 1 ? 'call ' : 'calls'}  ${methods.join(' ')}',
    );
  }
  return out.toString();
}

String _host(Operation o) {
  final base = o.baseUrl;
  if (base == null) return '(relative)';
  return Uri.tryParse(base)?.host.nonEmpty ?? base;
}

extension on String {
  String? get nonEmpty => isEmpty ? null : this;
}
