import 'calls.dart';
import 'http_file.dart';

/// A Dart file for tests with a `MockClient` from `package:http/testing.dart`
/// that answers each REST call with an empty JSON object, and anything else
/// with a 404 naming the request.
///
/// Routes are records of a pattern and a response, matched in order against
/// `METHOD path`. The output is what `dart format` writes, so it can be
/// checked in as is: every record holds a comment, which keeps it split
/// one field per line whatever its length.
String renderMockClient(Export export) {
  final routes = _routes(export);
  // A literal segment is more specific than a placeholder, so `/users/me`
  // has to be tried before `/users/{id}`.
  final patterns = routes.keys.toList();
  final order = [...patterns]
    ..sort((a, b) {
      final byWildcards = _wildcards(a).compareTo(_wildcards(b));
      return byWildcards != 0 ? byWildcards : patterns.indexOf(a).compareTo(patterns.indexOf(b));
    });
  final graphql = export.graphql.length;

  final out = StringBuffer()
    ..writeln('// Mock backend for ${export.name}, exported by api_atlas.')
    ..writeln('// Each route answers one call the app makes. Fill in the responses.');
  if (graphql > 0) {
    out.writeln('// GraphQL operations ($graphql) are not mocked.');
  }
  out
    ..writeln()
    ..writeln("import 'package:http/http.dart' as http;")
    ..writeln("import 'package:http/testing.dart';")
    ..writeln()
    ..writeln('/// Answers each backend call the app makes, and 404 for anything else.')
    ..writeln('MockClient mockBackend() => MockClient((request) async {')
    ..writeln(r"  final call = '${request.method} ${request.url.path}';")
    ..writeln('  for (final (pattern, respond) in _routes) {')
    ..writeln('    if (RegExp(pattern).hasMatch(call)) return respond(request);')
    ..writeln('  }')
    ..writeln(r"  return http.Response('No mock for ${request.method} ${request.url}', 404);")
    ..writeln('});')
    ..writeln()
    ..write('final _routes = <(String, http.Response Function(http.Request))>[');
  if (order.isNotEmpty) out.writeln();
  for (final pattern in order) {
    final calls = routes[pattern]!;
    out.writeln('  (');
    for (final site in calls.expand((c) => c.sites)) {
      out.writeln('    // ${site.location}');
    }
    out
      ..writeln('    ${_string(pattern)},')
      ..writeln('    // TODO: response for ${calls.first.title}')
      ..writeln("    (request) => http.Response('{}', 200),")
      ..writeln('  ),');
  }
  out.writeln('];');

  if (export.unresolved.isNotEmpty) {
    out
      ..writeln()
      ..writeln('// Not mocked: the method or URL is only known at runtime.');
    for (final op in export.unresolved) {
      out.writeln('// ${unresolvedLine(op)}');
    }
  }
  if (export.sdk.isNotEmpty) {
    out
      ..writeln()
      ..writeln('// Not mocked: sent through a backend SDK, not as plain HTTP.');
    for (final op in export.sdk) {
      out.writeln('// ${sdkLine(op)}');
    }
  }
  return out.toString();
}

/// The number of routes [renderMockClient] writes.
int mockRouteCount(Export export) => _routes(export).length;

/// REST calls by the pattern that matches them. Two hosts serving the same
/// path share a route.
Map<String, List<ExportCall>> _routes(Export export) {
  final routes = <String, List<ExportCall>>{};
  for (final call in export.rest) {
    routes.putIfAbsent(_pattern(call), () => []).add(call);
  }
  return routes;
}

/// `^GET /users/[^/]+/?$`. A path under a known host is matched from the
/// start; one under a base URL set at runtime may follow the base's own path.
String _pattern(ExportCall call) {
  final op = call.operation;
  final path = op.path.endsWith('/') ? op.path.substring(0, op.path.length - 1) : op.path;
  final regex = path.splitMapJoin(RegExp(r'\{[^{}]+\}'), onMatch: (_) => '[^/]+', onNonMatch: RegExp.escape);
  final base = op.baseUrl;
  final known = base != null && !base.startsWith('{');
  return '^${RegExp.escape(op.method)} ${known ? '' : '(?:/.*)?'}$regex/?\$';
}

int _wildcards(String pattern) => '[^/]+'.allMatches(pattern).length + (pattern.contains('(?:/.*)?') ? 1 : 0);

/// [text] as a Dart string literal, raw when it can be.
String _string(String text) {
  if (!text.contains("'")) return "r'$text'";
  if (!text.contains('"')) return 'r"$text"';
  final escaped = text.replaceAll(r'\', r'\\').replaceAll("'", r"\'").replaceAll(r'$', r'\$');
  return "'$escaped'";
}
