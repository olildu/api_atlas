import '../clients/graphql_document.dart';
import '../inventory/inventory.dart';
import '../inventory/operation.dart';
import 'facts.dart';
import 'template.dart';

/// Joins facts from all resolved files, finds wrappers, and turns call sites
/// into operations.
class Solver {
  final _calls = <CallSite>[];
  final _builders = <String, Template>{};
  final _variables = <String, Template>{};
  final _assignments = <String, List<Template>>{};
  final _injections = <String, List<Template>>{};
  final wrappers = <String, Wrapper>{};
  final _declared = <String, Wrapper>{};
  final _overrides = <String, Set<String>>{};
  final _clientOverrides = <String>{};
  final _declarations = <String, MemberLocation>{};

  /// Wrappers that build a request object and return it, as
  /// `QueuedRequest.mutation(...)` does, rather than send it.
  final _objectFactories = <String>{};

  /// Ids of the wrappers each operation goes through, as in its `via`.
  final _viaIds = Map<Operation, List<String>>.identity();

  /// Ids of variables and builders that were needed but never seen. The
  /// caller resolves the files declaring them and tries again.
  final missing = <String>{};

  void add(FileFacts facts) {
    _calls.addAll(facts.calls);
    _builders.addAll(facts.builders);
    _variables.addAll(facts.variables);
    for (final MapEntry(:key, :value) in facts.assignments.entries) {
      _assignments.putIfAbsent(key, () => []).addAll(value);
    }
    for (final MapEntry(:key, :value) in facts.injections.entries) {
      _injections.putIfAbsent(key, () => []).addAll(value);
    }
    wrappers.addAll(facts.declaredWrappers);
    _declared.addAll(facts.declaredWrappers);
    for (final MapEntry(:key, :value) in facts.overrides.entries) {
      _overrides.putIfAbsent(key, () => {}).addAll(value);
    }
    _clientOverrides.addAll(facts.clientOverrides);
    _declarations.addAll(facts.declarations);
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
        // A request object: the whole URL or document is what its
        // constructor was given, so the constructor is the wrapper.
        if (_requestObject(request.url, caller) case final constructor?) {
          if (!wrappers.containsKey(constructor)) {
            wrappers[constructor] = Wrapper(
              url: request.url,
              method: request.method,
              client: request.client,
              via: [caller, ...request.via],
              endpoint: request.endpoint,
              requestObject: constructor,
            );
            changed = true;
          }
          continue;
        }
        final url = _ownParamsOnly(request.url, caller);
        if (url.startsWithParam || (request.method?.hasParam ?? false)) {
          if (request.requestObject != null && site.returned && _buildsObject(site)) _objectFactories.add(caller);
          wrappers[caller] = Wrapper(
            url: url,
            method: request.method,
            client: request.client,
            via: request.via,
            endpoint: request.endpoint,
            requestObject: request.requestObject,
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
    // Wrappers found in early rounds kept what was known then, such as a
    // client's endpoint before the file registering it was read.
    wrappers
      ..clear()
      ..addAll(_declared);
    _objectFactories.clear();
    solve();
    _viaIds.clear();
    final called = {
      for (final site in _calls)
        if (wrappers.containsKey(site.callee)) site.callee,
    };
    bool reachedFromCallers(String wrapper) => called.contains(wrapper) || _clientOverrides.contains(wrapper);

    final byKey = <String, Operation>{};
    void add(Operation operation) {
      // `{url}` and `https://host/{url}` from the same site are one call.
      final key = '${operation.method} ${operation.path.replaceFirst(RegExp('^/'), '')} ${operation.location}';
      final existing = byKey[key];
      if (existing == null || _moreSpecific(operation, existing)) byKey[key] = operation;
    }

    // Request objects are reported where they're built, when that gives a
    // known URL; objects rebuilt from storage or JSON don't. Otherwise the
    // place that sends them is all we have.
    final resolvedObjects = <String>{};
    final sentObjects = <(String, Operation)>[];
    for (final site in _calls) {
      if (site.ignored) continue;
      final request = _request(site);
      if (request == null) continue;
      final caller = site.caller;
      if (caller != null && wrappers.containsKey(caller) && _isInternal(request) && reachedFromCallers(caller)) {
        continue;
      }
      final sentObject = _requestObject(request.url, caller);
      for (final operation in _operations(site, request, relative(site.file))) {
        _viaIds[operation] = request.via;
        if (sentObject != null) {
          sentObjects.add((sentObject, operation));
        } else if (request.requestObject case final object?) {
          if (operation.confidence == Confidence.heuristic) continue;
          resolvedObjects.add(object);
          if (!_buildsObject(site)) {
            add(operation);
            continue;
          }
          for (final (at, via) in _factoryCalls(site)) {
            add(at == null ? operation : _movedTo(operation, at, via, relative(at.file)));
          }
        } else {
          add(operation);
        }
      }
    }
    for (final (object, operation) in sentObjects) {
      if (!resolvedObjects.contains(object)) add(operation);
    }
    return byKey.values.toList()..sort(_byPathThenMethod);
  }

  /// The wrappers [operations] go through, with where each is declared and
  /// how many of them go through it. [operations] come from [operations].
  List<WrapperDeclaration> declaredWrappers(
    Iterable<Operation> operations, {
    required String Function(String file) relative,
  }) {
    final counts = <String, int>{};
    for (final operation in operations) {
      for (final id in {...?_viaIds[operation]}) {
        counts[id] = (counts[id] ?? 0) + 1;
      }
    }
    return [
      for (final MapEntry(key: id, value: count) in counts.entries)
        if (_declarations[id] case final declaration?)
          WrapperDeclaration(
            name: _nameOf(id),
            location: SourceLocation(relative(declaration.file), declaration.line, declaration.column),
            operations: count,
          ),
    ]..sort((a, b) {
      final byFile = a.location.path.compareTo(b.location.path);
      if (byFile != 0) return byFile;
      final byLine = a.location.line.compareTo(b.location.line);
      return byLine != 0 ? byLine : a.location.column.compareTo(b.location.column);
    });
  }

  /// Where a request object built at [site] is reported. An object a factory
  /// builds and returns, as in `static Req daily() => Req(query: ...)`, is
  /// reported where the factory is called, following factories that return
  /// what other factories built. Null stands for [site] itself, kept when the
  /// workspace never calls the factory. Each place comes with the factories
  /// in between, by id, the one called there first.
  List<(CallSite?, List<String>)> _factoryCalls(CallSite site, [Set<String> seen = const {}]) {
    final factory = site.caller;
    if (!site.returned || factory == null || seen.contains(factory)) return const [(null, [])];
    final calls = _calls.where((c) => c.callee == factory && !c.ignored);
    if (calls.isEmpty) return const [(null, [])];
    return [
      for (final call in calls)
        for (final (at, via) in _factoryCalls(call, {...seen, factory})) (at ?? call, [...via, call.callee]),
    ];
  }

  /// Whether [site] gives its caller the request object it builds: it calls
  /// the object's constructor or a factory, rather than a wrapper that sends
  /// the object itself.
  bool _buildsObject(CallSite site) =>
      site.callee == wrappers[site.callee]?.requestObject || _objectFactories.contains(site.callee);

  Operation _movedTo(Operation operation, CallSite at, List<String> via, String file) {
    final moved = Operation(
      method: operation.method,
      path: operation.path,
      baseUrl: operation.baseUrl,
      client: operation.client,
      location: SourceLocation(file, at.line, at.column),
      enclosing: at.callerName,
      via: [for (final id in via) _nameOf(id), ...operation.via],
      confidence: operation.confidence,
      expression: operation.expression,
      fields: operation.fields,
      document: operation.document,
      query: operation.query,
    );
    _viaIds[moved] = [...via, ...?_viaIds[operation]];
    return moved;
  }

  /// Alternatives that differ only in base URL are one call. Keep the one that
  /// names a host, and the secure scheme when a helper picks either.
  bool _moreSpecific(Operation a, Operation b) {
    if (b.baseUrl == null) return a.baseUrl != null;
    return a.baseUrl != null && a.baseUrl!.startsWith('https:') && !b.baseUrl!.startsWith('https:');
  }

  /// Whether a body's `'query'` entry is a GraphQL document: it reads as an
  /// operation, or the URL it's posted to names GraphQL. A search API's
  /// `{'query': 'pizza'}` is neither.
  bool _sendsGraphql(Template query, Template url) =>
      url.render().toLowerCase().contains('graphql') ||
      query.alternatives().any((q) => q.isPlainText && readOperation(q.render()) != null);

  /// The constructor whose parameter is the whole of [url], when that isn't
  /// [caller]: a field set by `Request(this.url)` and sent later.
  String? _requestObject(Template url, String? caller) {
    for (final alternative in url.alternatives()) {
      if (alternative.compact.parts case [Param(:final id)]) {
        final owner = _ownerOf(id);
        if (owner != caller) return owner;
      }
    }
    return null;
  }

  /// [url] with parameters of other functions, such as a base URL a
  /// constructor stored in a field, turned into runtime values. Only the
  /// caller's own parameters can make it a wrapper.
  Template _ownParamsOnly(Template url, String? caller) =>
      url.map((part) => part is Param && _ownerOf(part.id) != caller ? Template.hole(part.name) : null);

  String _ownerOf(String parameterId) => parameterId.substring(0, parameterId.lastIndexOf('('));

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
      // A client set up as `injected ?? Dio(BaseOptions(baseUrl: ...))` has
      // a known base URL in one of its alternatives.
      final fullUrl = base == null || _isAbsolute(url)
          ? url
          : Template.oneOf([
              for (final alternative in base.alternatives())
                alternative.parts.any((p) => p is Text) ? alternative + url : url,
            ]);
      if (env[graphqlKey] case final query? when _sendsGraphql(query, fullUrl)) {
        return _Request(
          url: query,
          method: Template.text('QUERY'),
          client: 'graphql',
          via: const [],
          urlSource: site.sources[graphqlKey],
          endpoint: fullUrl,
        );
      }
      return _Request(
        url: fullUrl,
        method: method,
        client: client.client,
        via: const [],
        urlSource: site.sources[urlKey],
      );
    }
    final wrapper = wrappers[site.callee];
    if (wrapper == null) return null;
    var url = wrapper.url.substitute(env);
    var endpoint = wrapper.endpoint?.substitute(env);
    if (wrapper.client != 'graphql' && endpoint != null) {
      url = _withBase(resolve(endpoint), url);
      endpoint = null;
    }
    return _Request(
      url: url,
      method: wrapper.method?.substitute(env),
      client: wrapper.client,
      via: [site.callee, ...wrapper.via],
      urlSource: _sourceOfParam(site, wrapper.url),
      endpoint: endpoint,
      requestObject: wrapper.requestObject,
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

  /// A variable's initializer, every value assigned to it elsewhere, and for
  /// a client looked up by type, every registration of that type. Several
  /// values are kept as alternatives.
  Template _variable(String id, Set<String> active) {
    if (active.contains(id)) return Template.hole(shortName(id), opaque: true);
    final values = [?_variables[id], ...?_assignments[id], ...?_injections[id]];
    if (values.isEmpty) {
      missing.add(id);
      return Template.hole(shortName(id));
    }
    final inner = {...active, id};
    return Template.oneOf([for (final value in values) resolve(value, inner)]);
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
    if (sdkClients.containsKey(request.client)) {
      yield* _sdkOperations(site, request, file);
      return;
    }
    final methods = request.method?.alternatives() ?? const [Template([])];
    for (final methodTemplate in methods) {
      final method = methodTemplate.isPlainText && !methodTemplate.isEmpty
          ? methodTemplate.render().toUpperCase()
          : '?';
      for (final alternative in request.url.alternatives()) {
        final url = alternative.closed().compact;
        final (:baseUrl, :path, :query) = _splitUrl(url);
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
          via: request.viaNames,
          confidence: unresolved ? Confidence.heuristic : Confidence.resolved,
          expression: unresolved ? request.urlSource : null,
          query: query,
        );
      }
    }
  }

  /// One operation per table, document or function the call can reach. The
  /// path is that name, such as `users/{id}`, with no base URL.
  Iterable<Operation> _sdkOperations(CallSite site, _Request request, String file) sync* {
    final method = request.method?.isPlainText ?? false ? request.method!.render() : '?';
    for (final alternative in request.url.alternatives()) {
      final url = alternative.closed().compact;
      final path = url.isOpaque ? '' : url.render().replaceFirst(RegExp('^/+'), '');
      final unresolved = method == '?' || !_hasLiteralPath(path);
      yield Operation(
        method: method,
        path: path,
        client: request.client,
        location: SourceLocation(file, site.line, site.column),
        enclosing: site.callerName,
        via: request.viaNames,
        confidence: unresolved ? Confidence.heuristic : Confidence.resolved,
        expression: unresolved ? request.urlSource : null,
      );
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
      final text = document.isOpaque ? null : _documentText(document);
      final operation = text == null ? null : readOperation(text);
      final path = operation?.name ?? operation?.fields.join(',') ?? '';
      yield Operation(
        method: operation?.type.toUpperCase() ?? fallback,
        path: path,
        baseUrl: endpoint,
        client: request.client,
        location: SourceLocation(file, site.line, site.column),
        enclosing: site.callerName,
        via: request.viaNames,
        confidence: path.isEmpty ? Confidence.heuristic : Confidence.resolved,
        expression: path.isEmpty ? request.urlSource : null,
        fields: operation?.fields ?? const [],
        document: operation == null ? null : normalizeDocument(text!),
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
    this.requestObject,
  });

  final Template url;
  final Template? method;
  final String client;

  /// Ids of the wrappers the request goes through, nearest first.
  final List<String> via;
  final String? urlSource;

  /// The GraphQL endpoint, when known.
  final Template? endpoint;

  final String? requestObject;

  List<String> get viaNames => [for (final id in via) _nameOf(id)];
}

/// `ApiClient.get` from `package:app/api.dart#ApiClient.get`.
String _nameOf(String id) => id.substring(id.indexOf('#') + 1);

/// [url] after [base], with one slash between them, when [base] has known
/// text and [url] isn't a full URL itself.
Template _withBase(Template base, Template url) {
  if (!base.parts.any((p) => p is Text) || _isAbsolute(url)) return url;
  final baseSlash = base.render().endsWith('/');
  if (url.compact.parts case [Text(:final value), ...final rest] when baseSlash && value.startsWith('/')) {
    return base + Template([Text(value.substring(1)), ...rest]);
  }
  if (!baseSlash && !url.render().startsWith('/') && !url.isEmpty) return base + Template.text('/') + url;
  return base + url;
}

bool _isAbsolute(Template url) => url.parts.firstOrNull is Text && _absolute.hasMatch((url.parts.first as Text).value);

final _scheme = RegExp(r'[a-z][a-z0-9+.-]*://', caseSensitive: false);

final _absolute = RegExp(r'^([a-z][a-z0-9+.-]*://[^/?#]*)(.*)$', caseSensitive: false);

/// Splits `https://api.example.com/users?x=1` into base URL, path and the
/// names of the query parameters. A leading hole followed by text, as in
/// `{baseUrl}/users` or `{baseUrl}users` (the base ends in a slash), is taken
/// as the base URL. A URL that is only a hole, or a hole and a query string,
/// stays as it is.
({String? baseUrl, String path, List<String> query}) _splitUrl(Template url) {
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
  } else if (url.parts case [Hole(:final name), Text(:final value), ...] when !value.startsWith(RegExp('[?#]'))) {
    baseUrl = '{$name}';
    rest = rest.substring(name.length + 2);
  } else if (url.parts case [Hole()]) {
    return (baseUrl: null, path: rest, query: const []);
  }
  var query = const <String>[];
  final queryStart = rest.indexOf('?');
  if (queryStart >= 0) {
    query = _queryNames(rest.substring(queryStart + 1));
    rest = rest.substring(0, queryStart);
  }
  rest = rest.replaceFirst(RegExp('^//+'), '/');
  // A URL that is only a runtime value, perhaps with a query, isn't a path.
  final wholeUrl = baseUrl == null && url.parts.firstOrNull is Hole && rest == '{${(url.parts.first as Hole).name}}';
  if (rest.isNotEmpty && !rest.startsWith('/') && !wholeUrl) rest = '/$rest';
  if (rest.isEmpty && baseUrl != null) rest = '/';
  return (baseUrl: baseUrl, path: rest, query: query);
}

/// `page` and `q` from `page=2&q={term}#top`. Names only known at runtime
/// are left out.
List<String> _queryNames(String query) {
  final hash = query.indexOf('#');
  if (hash >= 0) query = query.substring(0, hash);
  final names = <String>[];
  for (final pair in query.split('&')) {
    final name = pair.split('=').first;
    if (name.isNotEmpty && !name.contains('{') && !names.contains(name)) names.add(name);
  }
  return names;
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
