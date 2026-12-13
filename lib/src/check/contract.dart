import '../inventory/inventory.dart';
import '../inventory/operation.dart';
import 'openapi.dart';

class MethodMismatch {
  const MethodMismatch(this.operation, this.allowed);

  final Operation operation;

  /// Methods the spec allows on the matching paths, sorted.
  final List<String> allowed;
}

class ContractReport {
  const ContractReport({
    required this.root,
    required this.matched,
    required this.notInSpec,
    required this.methodMismatches,
    required this.unused,
    required this.unchecked,
    required this.external,
  });

  /// Absolute path of the scanned workspace.
  final String root;

  final List<Operation> matched;

  /// App calls whose path matches nothing in the spec.
  final List<Operation> notInSpec;

  final List<MethodMismatch> methodMismatches;

  /// Spec operations that no app call matches.
  final List<SpecOperation> unused;

  /// Calls whose method or path could not be worked out.
  final List<Operation> unchecked;

  /// Calls to hosts other than the spec's.
  final List<Operation> external;

  int get checked => matched.length + notInSpec.length + methodMismatches.length;

  bool get hasProblems => notInSpec.isNotEmpty || methodMismatches.isNotEmpty;
}

/// Compares the calls in [inventory] with [spec].
///
/// Calls to a host outside [hosts] (by default the hosts the spec's servers
/// name) are left out, as long as both the call's host and [hosts] are known.
ContractReport checkContract(Inventory inventory, OpenApiSpec spec, {Set<String>? hosts}) {
  final backendHosts = hosts ?? spec.hosts;
  final bases = [for (final base in spec.basePaths) _segments(base)];
  final specPaths = <String, List<SpecOperation>>{};
  for (final op in spec.operations) {
    (specPaths[op.path] ??= []).add(op);
  }

  final matched = <Operation>[];
  final notInSpec = <Operation>[];
  final mismatches = <MethodMismatch>[];
  final unchecked = <Operation>[];
  final external = <Operation>[];
  final used = <SpecOperation>{};

  for (final op in inventory.operations) {
    // An OpenAPI spec doesn't describe GraphQL operations or SDK calls.
    if (op.isGraphql || op.isSdk) continue;
    if (op.confidence == Confidence.heuristic || op.method == '?') {
      unchecked.add(op);
      continue;
    }
    final host = op.baseUrl == null ? null : parseHost(op.baseUrl!);
    if (host != null && backendHosts.isNotEmpty && !backendHosts.contains(host)) {
      external.add(op);
      continue;
    }

    final candidates = _candidates(_segments(op.path), bases);
    final scored = [
      for (final MapEntry(key: path, value: ops) in specPaths.entries)
        if (_bestScore(candidates, _segments(path)) case final score?) (score: score, ops: ops),
    ];
    if (scored.isEmpty) {
      notInSpec.add(op);
      continue;
    }
    final allowing = [
      for (final s in scored)
        if (s.ops.any((o) => o.method == op.method)) s,
    ];
    if (allowing.isEmpty) {
      final allowed = {for (final s in scored) ...s.ops.map((o) => o.method)}.toList()..sort();
      mismatches.add(MethodMismatch(op, allowed));
      continue;
    }
    matched.add(op);
    final best = allowing.map((s) => s.score).reduce((a, b) => a > b ? a : b);
    for (final s in allowing) {
      if (s.score == best) used.addAll(s.ops.where((o) => o.method == op.method));
    }
  }

  return ContractReport(
    root: inventory.root,
    matched: matched,
    notInSpec: notInSpec,
    methodMismatches: mismatches,
    unused: [
      for (final op in spec.operations)
        if (!used.contains(op)) op,
    ],
    unchecked: unchecked,
    external: external,
  );
}

/// Whether the app path [appPath] can name the spec path [specPath]. A
/// placeholder on either side matches any segment, and a trailing slash is
/// ignored.
bool pathsMatch(String appPath, String specPath) => _score(_segments(appPath), _segments(specPath)) != null;

List<String> _segments(String path) => [
  for (final segment in path.split('/'))
    if (segment.isNotEmpty) segment,
];

/// The app path as written, plus the rest of it after each base path it
/// starts with.
List<List<String>> _candidates(List<String> app, List<List<String>> bases) => [
  app,
  for (final base in bases)
    if (base.isNotEmpty && _score(app.take(base.length).toList(), base) != null) app.sublist(base.length),
];

int? _bestScore(List<List<String>> candidates, List<String> spec) {
  int? best;
  for (final app in candidates) {
    final score = _score(app, spec);
    if (score != null && (best == null || score > best)) best = score;
  }
  return best;
}

/// Null when the paths don't match; otherwise higher for closer matches, so
/// `/users/me` prefers a spec `/users/me` over `/users/{id}`.
int? _score(List<String> app, List<String> spec) {
  if (app.length != spec.length) return null;
  var score = 0;
  for (var i = 0; i < app.length; i++) {
    final (a, s) = (app[i], spec[i]);
    if (a == s) {
      score += 2;
    } else if (_matchesSegment(a, s)) {
      if (_hasPlaceholder(a) && _hasPlaceholder(s)) score++;
    } else {
      return null;
    }
  }
  return score;
}

bool _matchesSegment(String app, String spec) =>
    (_hasPlaceholder(spec) && _pattern(spec).hasMatch(app)) || (_hasPlaceholder(app) && _pattern(app).hasMatch(spec));

final _placeholder = RegExp(r'\{[^}]*\}');

bool _hasPlaceholder(String segment) => _placeholder.hasMatch(segment);

/// `{id}.json` gives a pattern matching `42.json` and `{x}.json`.
RegExp _pattern(String segment) =>
    RegExp('^${segment.splitMapJoin(_placeholder, onMatch: (_) => '.+', onNonMatch: RegExp.escape)}\$');
