import '../flow/call_graph.dart';
import '../flow/facts.dart';
import '../flow/template.dart';
import '../inventory/inventory.dart';
import '../inventory/operation.dart';

/// How far up from a request `call-in-build` looks for a `build` method.
const buildDepth = 3;

/// Most severe first.
enum Severity { error, warning, info }

class Finding {
  const Finding({
    required this.rule,
    required this.severity,
    required this.location,
    required this.message,
    required this.fix,
    this.also = const [],
  });

  final String rule;
  final Severity severity;
  final SourceLocation location;

  /// What was found and why it matters, in one line.
  final String message;
  final String fix;

  /// Other places the same finding applies to.
  final List<SourceLocation> also;

  Map<String, Object?> toJson() => {
    'rule': rule,
    'severity': severity.name,
    'location': location.toJson(),
    'message': message,
    'fix': fix,
    if (also.isNotEmpty) 'also': [for (final l in also) l.toJson()],
  };
}

/// Runs every rule over [inventory]. `call-in-build` and `call-in-loop` need
/// a scan that followed callers; without one they only look at the line
/// that sends each request.
List<Finding> lint(Inventory inventory) {
  final graph = inventory.calls;
  final findings = <Finding>[
    ..._insecureAndDevHosts(inventory.operations),
    for (final op in inventory.operations) ...[?_secretInUrl(op)],
    ..._duplicates(inventory.operations),
    if (graph != null) ...[
      ..._callsInBuild(inventory.operations, graph),
      ..._callsInLoops(inventory.operations, graph),
    ],
  ];
  return findings..sort((a, b) {
    final bySeverity = a.severity.index.compareTo(b.severity.index);
    if (bySeverity != 0) return bySeverity;
    final byRule = a.rule.compareTo(b.rule);
    if (byRule != 0) return byRule;
    final byPath = a.location.path.compareTo(b.location.path);
    return byPath != 0 ? byPath : a.location.line.compareTo(b.location.line);
  });
}

/// Hosts a phone talks to while the app is developed: the machine itself,
/// the Android emulator's alias for it, and the local network.
bool isLocalHost(String host) =>
    host == 'localhost' ||
    host == '0.0.0.0' ||
    host == '::1' ||
    host == '[::1]' ||
    host == '10.0.2.2' ||
    host == '10.0.3.2' ||
    host.startsWith('127.') ||
    host.startsWith('192.168.') ||
    host.startsWith('10.') ||
    RegExp(r'^172\.(1[6-9]|2\d|3[01])\.').hasMatch(host) ||
    host.endsWith('.local') ||
    host.endsWith('.localhost');

const _devLabels = {
  'dev',
  'develop',
  'development',
  'test',
  'testing',
  'staging',
  'stage',
  'stg',
  'qa',
  'uat',
  'sandbox',
};

/// Why [host] looks like it isn't production, or null. Only the labels
/// before the top-level domain are read, so `api.example.dev` is fine.
String? devHostReason(String host) {
  if (isLocalHost(host)) return 'is a local or emulator address';
  if (host.contains('ngrok')) return 'is an ngrok tunnel';
  final labels = host.split('.');
  for (final label in labels.take(labels.length - 1)) {
    if (label.contains('staging')) return 'names a staging server';
    for (final part in label.split('-')) {
      if (_devLabels.contains(part)) return "names a '$part' server";
    }
  }
  return null;
}

final _origin = RegExp(r'^([a-zA-Z][a-zA-Z0-9+.-]*)://([^/:?#]+)');

/// One finding per base URL, at the first call that uses it.
Iterable<Finding> _insecureAndDevHosts(List<Operation> operations) sync* {
  final byBase = <String, List<Operation>>{};
  for (final op in operations) {
    final base = op.baseUrl;
    if (base == null || !_origin.hasMatch(base)) continue;
    byBase.putIfAbsent(base, () => []).add(op);
  }
  for (final MapEntry(key: base, value: ops) in byBase.entries) {
    final match = _origin.firstMatch(base)!;
    final scheme = match[1]!.toLowerCase();
    final host = match[2]!.toLowerCase();
    if (host.contains('{')) continue;
    final calls = ops.length == 1 ? 'its call' : 'its ${ops.length} calls';
    final also = [for (final op in ops.skip(1)) op.location];
    if (scheme == 'http' && !isLocalHost(host)) {
      yield Finding(
        rule: 'insecure-http',
        severity: Severity.error,
        location: ops.first.location,
        message: '$base is plain HTTP: anyone on the network can read and change $calls.',
        fix: 'Use https://, and serve the backend over TLS if it is not already.',
        also: also,
      );
    }
    if (devHostReason(host) case final reason?) {
      yield Finding(
        rule: 'dev-host',
        severity: Severity.warning,
        location: ops.first.location,
        message: '$base $reason, so a release build would send $calls there.',
        fix: 'Read the base URL from the build flavor or --dart-define, or ignore the call if it is debug-only.',
        also: also,
      );
    }
  }
}

const _secretNames = {
  'key',
  'apikey',
  'api_key',
  'api-key',
  'token',
  'access_token',
  'accesstoken',
  'auth_token',
  'id_token',
  'refresh_token',
  'secret',
  'client_secret',
  'password',
  'passwd',
  'pwd',
};

Finding? _secretInUrl(Operation op) {
  final names = [
    for (final name in op.query)
      if (_secretNames.contains(name.toLowerCase())) name,
  ];
  if (names.isEmpty) return null;
  return Finding(
    rule: 'secret-in-url',
    severity: Severity.error,
    location: op.location,
    message:
        '${op.method} ${op.target} sends ${names.map((n) => '`$n`').join(', ')} in the URL, '
        'where server and proxy logs and the browser history keep it.',
    fix: 'Send it in a header such as Authorization, or in the request body.',
  );
}

Iterable<Finding> _duplicates(List<Operation> operations) sync* {
  final byCall = <String, List<Operation>>{};
  for (final op in operations) {
    if (op.confidence == Confidence.heuristic) continue;
    byCall.putIfAbsent('${op.method} ${op.baseUrl ?? ''}${op.path}', () => []).add(op);
  }
  for (final ops in byCall.values) {
    final places = {for (final op in ops) '${op.location}': op.location}.values.toList();
    if (places.length < 3) continue;
    final op = ops.first;
    yield Finding(
      rule: 'duplicate-call',
      severity: Severity.info,
      location: places.first,
      message: '${op.method} ${op.target} is sent from ${places.length} places; a change to it has to be made in each.',
      fix: 'Send it from one repository or service method and call that.',
      also: places.skip(1).toList(),
    );
  }
}

/// Requests made while a widget builds. `build` runs on every rebuild, so
/// these go out again each time. Closures in `build`, such as `onPressed`,
/// are skipped: they run when tapped. So are graphql_flutter's `Query`
/// widgets and hooks, which are meant to be used in `build`.
Iterable<Finding> _callsInBuild(List<Operation> operations, CallGraph graph) sync* {
  final seen = <String>{};
  for (final op in operations) {
    final site = graph.site(op.location);
    if (site == null || site.caller == null || _isRequestWidget(site.callee)) continue;
    final place = _buildReaching(site, graph);
    if (place == null || !seen.add(_key(place))) continue;
    final direct = _same(place, op.location);
    yield Finding(
      rule: 'call-in-build',
      severity: Severity.warning,
      location: place,
      message: direct
          ? '${op.method} ${op.target} is sent from build, which runs on every rebuild.'
          : '${op.method} ${op.target} (${op.location}) is sent from build, which runs on every rebuild.',
      fix: 'Start it in initState or a Bloc, or keep the Future in a field and give that to the FutureBuilder.',
    );
  }
}

/// Where a call leading to [site] is written in a widget's `build`, at most
/// [buildDepth] calls up. Each step out of a widget must not be in a
/// closure.
SourceLocation? _buildReaching(CallEdge site, CallGraph graph) {
  var frontier = [site];
  final seen = <String>{};
  for (var level = 0; level <= buildDepth && frontier.isNotEmpty; level++) {
    final next = <CallEdge>[];
    for (final edge in frontier) {
      final caller = edge.caller!;
      final owner = graph.classOf(caller);
      final inWidget = owner != null && (owner.kind == ClassKind.widget || owner.kind == ClassKind.state);
      if (edge.ignored || edge.location == null || (inWidget && edge.inClosure)) continue;
      if (inWidget && shortName(caller) == 'build') return edge.location;
      if (!seen.add(caller)) continue;
      next.addAll(graph.callersOf(caller).where((e) => e.caller != null));
    }
    frontier = next;
  }
  return null;
}

bool _isRequestWidget(String callee) {
  final name = shortName(callee);
  return const {'Query', 'Mutation', 'Subscription', 'Operation'}.contains(name) || name.startsWith('use');
}

/// Requests sent once per element of something: written in a loop, or in a
/// method that a loop calls directly.
Iterable<Finding> _callsInLoops(List<Operation> operations, CallGraph graph) sync* {
  final seen = <String>{};
  for (final op in operations) {
    final site = graph.site(op.location);
    if (site == null) continue;
    final loops = [
      if (site.inLoop) op.location,
      if (!site.inLoop && site.caller != null)
        for (final edge in graph.callersOf(site.caller!))
          if (edge.inLoop && !edge.ignored) ?edge.location,
    ];
    for (final place in loops) {
      if (!seen.add(_key(place))) continue;
      final direct = _same(place, op.location);
      yield Finding(
        rule: 'call-in-loop',
        severity: Severity.warning,
        location: place,
        message: direct
            ? '${op.method} ${op.target} is sent once per element of a loop.'
            : '${op.method} ${op.target} (${op.location}) is sent once per element of a loop.',
        fix: 'Fetch the elements in one request if the backend allows it, or cache by key.',
      );
    }
  }
}

String _key(SourceLocation l) => '$l:${l.column}';

bool _same(SourceLocation a, SourceLocation b) => _key(a) == _key(b);
