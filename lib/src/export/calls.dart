import 'package:path/path.dart' as p;

import '../inventory/inventory.dart';
import '../inventory/operation.dart';

/// One request to export: every call site that sends the same method to the
/// same URL, or the same GraphQL document.
class ExportCall {
  ExportCall(this.sites, {required this.base});

  /// The call sites, in inventory order. They agree on everything but where
  /// they are.
  final List<Operation> sites;

  /// The variable that holds the base URL, or the GraphQL endpoint.
  final String base;

  Operation get operation => sites.first;

  bool get isGraphql => operation.isGraphql;

  /// `GET /users/{id}`, or `QUERY me`.
  String get title => operation.key;

  /// The URL with variables in `{{name}}` form: the base variable followed
  /// by the path, whose placeholders become variables of their own.
  String get url => isGraphql ? '{{$base}}' : '{{$base}}${withVariables(operation.path)}';

  /// The path parameters, in order.
  List<String> get params => isGraphql ? const [] : placeholderNames(operation.path);

  /// Whether a request of this method usually carries a body.
  bool get hasBody => isGraphql || const {'POST', 'PUT', 'PATCH'}.contains(operation.method);
}

/// The inventory as test material: the calls that can be sent, once each,
/// and the ones whose method or URL is only known at runtime.
class Export {
  Export._(this.name, this.calls, this.unresolved, this.sdk, this.variables);

  factory Export.of(Inventory inventory) {
    final names = _Names();
    final grouped = <String, List<Operation>>{};
    final bases = <String, String>{};
    final unresolved = <Operation>[];
    final sdk = <Operation>[];
    for (final op in inventory.operations) {
      if (op.isSdk) {
        sdk.add(op);
        continue;
      }
      if (!_canSend(op)) {
        unresolved.add(op);
        continue;
      }
      final key = [op.method, op.baseUrl, op.path, if (op.isGraphql) op.document].join('\n');
      grouped.putIfAbsent(key, () => []).add(op);
    }

    final variables = <String, String>{};
    String baseOf(Operation op) {
      final id = '${op.isGraphql} ${op.baseUrl}';
      if (bases[id] case final known?) return known;
      final base = op.baseUrl;
      // A base URL the code doesn't show, or a placeholder like
      // `{BASE_API_URL}` the app reads at runtime, is an empty variable for
      // the reader to fill in. Calls that agree on its name share it.
      final runtime = switch (base) {
        null when !op.isGraphql => 'baseUrl',
        final value? when !op.isGraphql => _wholePlaceholder.firstMatch(value)?.group(1),
        _ => null,
      };
      if (runtime != null) {
        var name = variableName(runtime);
        if (variables[name]?.isNotEmpty ?? false) name = names.claim(name);
        names.taken.add(name);
        variables[name] = '';
        return bases[id] = name;
      }
      final name = names.claim(op.isGraphql ? 'graphqlEndpoint' : _hostName(base!));
      variables[name] = base == null ? '' : withVariables(base);
      return bases[id] = name;
    }

    final calls = [for (final sites in grouped.values) ExportCall(sites, base: baseOf(sites.first))];
    // Placeholders inside a base URL, such as `https://{region}.example.com`,
    // and path parameters come after the bases.
    for (final value in [...variables.values]) {
      for (final name in placeholderNames(value)) {
        variables.putIfAbsent(name, () => '');
      }
    }
    for (final call in calls) {
      for (final name in call.params) {
        variables.putIfAbsent(name, () => '');
      }
    }
    return Export._(p.basename(inventory.root), calls, unresolved, sdk, variables);
  }

  /// The scanned project's folder name.
  final String name;

  final List<ExportCall> calls;

  /// Calls left out because their method or URL is only known at runtime.
  final List<Operation> unresolved;

  /// Calls left out because they go through a backend SDK, such as a
  /// Firestore read, rather than as a plain HTTP request.
  final List<Operation> sdk;

  /// Calls written as comments only.
  int get left => unresolved.length + sdk.length;

  /// Variable names and their values, empty when the reader has to fill
  /// them in. Base URLs and endpoints come first, then path parameters.
  final Map<String, String> variables;

  List<ExportCall> get rest => [
    for (final call in calls)
      if (!call.isGraphql) call,
  ];

  List<ExportCall> get graphql => [
    for (final call in calls)
      if (call.isGraphql) call,
  ];
}

/// A call can be sent when its method and URL are known. A GraphQL operation
/// also needs its document.
bool _canSend(Operation op) =>
    op.confidence != Confidence.heuristic &&
    op.method != '?' &&
    op.path.isNotEmpty &&
    (!op.isGraphql || op.document != null);

final _placeholder = RegExp(r'\{([^{}]+)\}');

final _wholePlaceholder = RegExp(r'^\{([^{}]+)\}$');

/// [text] with each `{name}` placeholder as a `{{name}}` variable.
String withVariables(String text) => text.replaceAllMapped(_placeholder, (m) => '{{${variableName(m.group(1)!)}}}');

/// The variable names of the `{name}` placeholders in [text], once each.
List<String> placeholderNames(String text) =>
    {for (final match in _placeholder.allMatches(text)) variableName(match.group(1)!)}.toList();

/// [raw] as a name every client accepts: letters, digits and underscores.
String variableName(String raw) {
  final name = raw.replaceAll(RegExp(r'[^A-Za-z0-9_]+'), '_').replaceAll(RegExp(r'^_+|_+$'), '');
  return name.isEmpty ? 'value' : name;
}

/// `https://api.example.com` gives `apiExample`: the host's labels in camel
/// case, without `www` and the top-level domain.
String _hostName(String baseUrl) {
  final host = _authority.firstMatch(baseUrl)?.group(1) ?? baseUrl;
  var labels = host.split('.').where((l) => l.isNotEmpty && l != 'www').toList();
  if (labels.length > 1 && RegExp(r'^[a-z]+$', caseSensitive: false).hasMatch(labels.last)) {
    labels = labels.sublist(0, labels.length - 1);
  }
  final words = labels.expand((l) => l.split(RegExp('[^A-Za-z0-9]+'))).where((w) => w.isNotEmpty).toList();
  if (words.isEmpty) return 'baseUrl';
  final name = [
    words.first.toLowerCase(),
    for (final word in words.skip(1)) '${word[0].toUpperCase()}${word.substring(1).toLowerCase()}',
  ].join();
  return RegExp('^[0-9]').hasMatch(name) ? 'host$name' : name;
}

final _authority = RegExp(r'^[a-z][a-z0-9+.-]*://(?:[^@/?#]*@)?([^/:?#]+)', caseSensitive: false);

/// Hands out variable names, numbering the second and later uses of one.
class _Names {
  final taken = <String>{};

  String claim(String name) {
    var candidate = name;
    for (var n = 2; taken.contains(candidate); n++) {
      candidate = '$name$n';
    }
    taken.add(candidate);
    return candidate;
  }
}
