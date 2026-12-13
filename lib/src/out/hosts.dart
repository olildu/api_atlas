import 'dart:math';

import '../inventory/inventory.dart';
import '../inventory/operation.dart';
import 'style.dart';

/// One line per host the app calls, busiest first. Calls without a known base
/// URL go to whatever backend the app is configured with at runtime, and are
/// grouped as `(relative)`, or `(graphql)` for GraphQL operations. Calls
/// through a backend SDK are grouped by it: `(supabase)`, `(firestore)`,
/// `(functions)`.
String renderHosts(Inventory inventory, {Style style = Style.plain}) {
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
      '${host.padRight(width)}  ${style.dim('${'${calls.length}'.padLeft(4)} ${calls.length == 1 ? 'call ' : 'calls'}')}  '
      '${methods.map(style.method).join(' ')}',
    );
  }
  return out.toString();
}

String _host(Operation o) {
  if (o.isSdk) return '(${o.client})';
  final base = o.baseUrl;
  if (base == null) return o.isGraphql ? '(graphql)' : '(relative)';
  return hostOf(base) ?? base;
}

/// The host of [baseUrl], or null when it has no scheme, as with `{baseUrl}`.
// Not Uri.parse: it lowercases the host and escapes placeholders like
// `{site}.example.com`.
String? hostOf(String baseUrl) => _authority.firstMatch(baseUrl)?.group(1);

final _authority = RegExp(r'^[a-z][a-z0-9+.-]*://(?:[^@/?#]*@)?([^/:?#]+)', caseSensitive: false);
