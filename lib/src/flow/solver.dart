import '../clients/graphql_document.dart';
import '../inventory/operation.dart';
import 'facts.dart';
import 'template.dart';

/// Joins facts from all resolved files, finds wrappers, and turns call sites
/// into operations.
class Solver {
  final _calls = <CallSite>[];
  final _builders = <String, Template>{};
  final _variables = <String, Template>{};
  final wrappers = <String, Wrapper>{};
  final _overrides = <String, Set<String>>{};
  final _clientOverrides = <String>{};

  /// Ids of variables and builders that were needed but never seen. The
  /// caller resolves the files declaring them and tries again.
  final missing = <String>{};

  void add(FileFacts facts) {
    _calls.addAll(facts.calls);
    _builders.addAll(facts.builders);
    _variables.addAll(facts.variables);
    wrappers.addAll(facts.declaredWrappers);
    for (final MapEntry(:key, :value) in facts.overrides.entries) {
      _overrides.putIfAbsent(key, () => {}).addAll(value);
    }
    _clientOverrides.addAll(facts.clientOverrides);
  }

  /// Finds wrappers until no new ones appear. Returns the number found.
  int solve() {
    final before = wrappers.length;
    var changed = true;
    while (changed) {
      changed = false;
      for (final site in _calls) {
        final caller = site.caller;
        if (caller == null || wrappers.containsKey(caller)) continue;
        final request = _request(site);
        if (request == null) continue;
        if (request.url.startsWithParam || (request.method?.hasParam ?? false)) {
          wrappers[caller] = Wrapper(
            url: request.url,
            method: request.method,
            client: request.client,
            via: request.via,
            endpoint: request.endpoint,
          );
          changed = true;
        }
      }
    }
    return wrappers.length - before;
  }

  /// A wrapper's own call is skipped in favour of its callers', unless nothing
  /// in the workspace calls it: then the request comes from outside the app
  /// (a library calling an override, say) and the call inside is all we have.
  List<Operation> operations({required String Function(String file) relative}) {
    final called = {
      for (final site in _calls)
        if (wrappers.containsKey(site.callee)) site.callee,
    };
    bool reachedFromCallers(String wrapper) => called.contains(wrapper) || _clientOverrides.contains(wrapper);

    final byKey = <String, Operation>{};
    for (final site in _calls) {
      if (site.ignored) continue;
      final request = _request(site);
      if (request == null) continue;
      final caller = site.caller;
      if (caller != null && wrappers.containsKey(caller) && _isInternal(request) && reachedFromCallers(caller)) {
        continue;
      }
      for (final operation in _operations(site, request, relative(site.file))) {
        // `{url}` and `https://host/{url}` from the same site are one call.
        final key = '${operation.method} ${operation.path.replaceFirst(RegExp('^/'), '')} ${operation.location}';
        final existing = byKey[key];
        if (existing == null || _moreSpecific(operation, existing)) byKey[key] = operation;
      }
    }
    return byKey.values.toList()..sort(_byPathThenMethod);
  }

  /// Alternatives that differ only in base URL are one call. Keep the one that
  /// names a host, and the secure scheme when a helper picks either.
  bool _moreSpecific(Operation a, Operation b) {
    if (b.baseUrl == null) return a.baseUrl != null;
    return a.baseUrl != null && a.baseUrl!.startsWith('https:') && !b.baseUrl!.startsWith('https:');
  }

  bool _isInternal(_Request r) => r.url.startsWithParam || (r.method?.hasParam ?? false);

  _Request? _request(CallSite site) {
    final env = {for (final MapEntry(:key, :value) in site.args.entries) key: resolve(value)};
    if (site.client case final client?) {
      final method = switch ((client.method, env[methodKey], client.defaultMethod)) {
        (final fixed?, _, _) => Template.text(fixed),
        (_, final passed?, _) => passed,
        (_, _, final fallback?) => Template.text(fallback),
        _ => Template.hole('method', opaque: true),
      };
      final url = env[urlKey] ?? Template.hole('url', opaque: true);
      final base = env[baseKey];
      if (client.isGraphql) {
        return _Request(
          url: url,
          method: method,
          client: client.client,
          via: const [],
          urlSource: site.sources[urlKey],
          endpoint: base,
        );
      }
      final knownBase = base != null && base.parts.any((p) => p is Text);
      return _Request(
        url: !knownBase || _isAbsolute(url) ? url : base + url,
        method: method,
        client: client.client,
        via: const [],
        urlSource: site.sources[urlKey],
      );
    }
    final wrapper = wrappers[site.callee];
    if (wrapper == null) return null;
    final url = wrapper.url.substitute(env);
    return _Request(
      url: url,
      method: wrapper.method?.substitute(env),
      client: wrapper.client,
      via: [site.calleeName, ...wrapper.via],
      urlSource: _sourceOfParam(site, wrapper.url),
      endpoint: wrapper.endpoint?.substitute(env),
    );
  }

  String? _sourceOfParam(CallSite site, Template url) {
    for (final alternative in url.alternatives()) {
      for (final part in alternative.parts) {
        if (part is Param) return site.sources[part.id];
      }
    }
    return null;
  }

  /// Replaces variable references and builder calls with what they evaluate to.
  Template resolve(Template template, [Set<String> active = const {}]) => template.map(
    (part) => switch (part) {
      VarRef(:final id) => _variable(id, active),
      Call(:final callee, :final args) => _builderCall(callee, args, active),
      _ => null,
    },
  );

  Template _variable(String id, Set<String> active) {
    if (active.contains(id)) return Template.hole(shortName(id), opaque: true);
    final value = _variables[id];
    if (value == null) {
      missing.add(id);
      return Template.hole(shortName(id));
    }
    return resolve(value, {...active, id});
  }

  /// A call to a function or getter in the workspace. When subclasses
  /// override it, each override is one alternative.
  Template _builderCall(String callee, Map<String, Template> args, Set<String> active) {
    final body = _builders[callee];
    final overriders = _overrides[callee] ?? const <String>{};
    if (active.contains(callee) || (body == null && overriders.isEmpty)) {
      if (body == null) missing.add(callee);
      return Template.hole(shortName(callee), opaque: true);
    }
    final env = {for (final MapEntry(:key, :value) in args.entries) key: resolve(value, active)};
    final inner = {...active, callee};
    return Template.oneOf([
      if (body != null) resolve(body.substitute(env), inner),
      for (final id in overriders) _implementation(id, env, inner),
    ]);
  }

  Template _implementation(String id, Map<String, Template> env, Set<String> active) {
    if (_builders[id] case final body?) return resolve(body.substitute(env), active);
    if (_variables.containsKey(id)) return _variable(id, active);
    missing.add(id);
    return Template.hole(shortName(id), opaque: true);
  }

  Iterable<Operation> _operations(CallSite site, _Request request, String file) sync* {
    if (request.client == 'graphql') {
      yield* _graphqlOperations(site, request, file);
      return;
    }
    final methods = request.method?.alternatives() ?? const [Template([])];
    for (final methodTemplate in methods) {
      final method = methodTemplate.isPlainText && !methodTemplate.isEmpty
          ? methodTemplate.render().toUpperCase()
          : '?';
      for (final alternative in request.url.alternatives()) {
        final url = alternative.closed().compact;
        final (:baseUrl, :path) = _splitUrl(url);
        // A literal URL is known even when its path is just `/`, and an
        // unknown value followed by a path is only an unknown base URL.
        final opaque = url.isOpaque && baseUrl == null;
        final unresolved = method == '?' || opaque || (!url.isPlainText && !_hasLiteralPath(path));
        yield Operation(
          method: method,
          path: path,
          baseUrl: baseUrl,
          client: request.client,
          location: SourceLocation(file, site.line, site.column),
          enclosing: site.callerName,
          via: request.via,
          confidence: unresolved ? Confidence.heuristic : Confidence.resolved,
          expression: unresolved ? request.urlSource : null,
        );
      }
    }
  }

  /// One operation per document the call can send. The path column holds
  /// the operation name, or its top-level fields when it has none.
  Iterable<Operation> _graphqlOperations(CallSite site, _Request request, String file) sync* {
    final fallback = request.method?.isPlainText ?? false ? request.method!.render() : '?';
    final endpoint = switch (request.endpoint?.closed().compact) {
      final e? when !e.isOpaque && e.parts.any((p) => p is Text) => e.render(),
      _ => null,
    };
    for (final alternative in request.url.alternatives(limit: 64)) {
      final document = alternative.closed().compact;
      final operation = document.isOpaque ? null : readOperation(_documentText(document));
      final path = operation?.name ?? operation?.fields.join(',') ?? '';
      yield Operation(
        method: operation?.type.toUpperCase() ?? fallback,
        path: path,
        baseUrl: endpoint,
        client: request.client,
        location: SourceLocation(file, site.line, site.column),
        enclosing: site.callerName,
        via: request.via,
        confidence: path.isEmpty ? Confidence.heuristic : Confidence.resolved,
        expression: path.isEmpty ? request.urlSource : null,
        fields: operation?.fields ?? const [],
      );
    }
  }
}

/// The document's text with runtime values, such as interpolated fragments,
/// left blank.
String _documentText(Template document) => document.parts.map((p) => p is Text ? p.value : ' ').join();

class _Request {
  const _Request({
    required this.url,
    required this.method,
    required this.client,
    required this.via,
    this.urlSource,
    this.endpoint,
  });

  final Template url;
  final Template? method;
  final String client;
  final List<String> via;
  final String? urlSource;

  /// The GraphQL endpoint, when known.
  final Template? endpoint;
}

bool _isAbsolute(Template url) => url.parts.firstOrNull is Text && _absolute.hasMatch((url.parts.first as Text).value);

final _scheme = RegExp(r'[a-z][a-z0-9+.-]*://', caseSensitive: false);

final _absolute = RegExp(r'^([a-z][a-z0-9+.-]*://[^/?#]*)(.*)$', caseSensitive: false);

/// Splits `https://api.example.com/users?x=1` into base URL and path, and
/// drops the query string. A leading hole followed by text, as in
/// `{baseUrl}/users` or `{baseUrl}users` (the base ends in a slash), is taken
/// as the base URL. A URL that is only a hole stays as it is.
({String? baseUrl, String path}) _splitUrl(Template url) {
  String? baseUrl;
  var rest = url.render();
  // A base URL followed by an absolute one: the absolute URL wins, as in Dio.
  final nested = _scheme.allMatches(rest).lastOrNull;
  if (nested != null && nested.start > 0) {
    rest = rest.substring(nested.start);
    url = Template.text(rest);
  }
  if (_absolute.firstMatch(rest) case final match?) {
    baseUrl = match.group(1);
    rest = match.group(2)!;
  } else if (url.parts case [Hole(:final name), Text(), ...]) {
    baseUrl = '{$name}';
    rest = rest.substring(name.length + 2);
  } else if (url.parts case [Hole()]) {
    return (baseUrl: null, path: rest);
  }
  final query = rest.indexOf('?');
  if (query >= 0) rest = rest.substring(0, query);
  rest = rest.replaceFirst(RegExp('^//+'), '/');
  if (rest.isNotEmpty && !rest.startsWith('/')) rest = '/$rest';
  if (rest.isEmpty && baseUrl != null) rest = '/';
  return (baseUrl: baseUrl, path: rest);
}

/// Whether any segment of [path] is literal text rather than a placeholder.
bool _hasLiteralPath(String path) =>
    path.split('/').any((segment) => segment.isNotEmpty && !RegExp(r'^\{[^}]*\}$').hasMatch(segment));

int _byPathThenMethod(Operation a, Operation b) {
  final byPath = a.path.compareTo(b.path);
  if (byPath != 0) return byPath;
  final byMethod = a.method.compareTo(b.method);
  if (byMethod != 0) return byMethod;
  final byFile = a.location.path.compareTo(b.location.path);
  return byFile != 0 ? byFile : a.location.line.compareTo(b.location.line);
}
