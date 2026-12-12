import 'dart:io';

import 'package:yaml/yaml.dart';

/// A spec file that is missing, unreadable or not an OpenAPI document.
class SpecException implements Exception {
  SpecException(this.message);

  final String message;

  @override
  String toString() => message;
}

class SpecOperation {
  const SpecOperation(this.method, this.path);

  /// Upper-case HTTP method.
  final String method;

  /// Path template as written in the spec, without the base path.
  final String path;

  String get key => '$method $path';

  Map<String, Object?> toJson() => {'method': method, 'path': path};

  @override
  String toString() => key;
}

class OpenApiSpec {
  const OpenApiSpec({required this.operations, this.basePaths = const [], this.hosts = const {}});

  /// Sorted by path, then method.
  final List<SpecOperation> operations;

  /// Path prefixes from Swagger 2 `basePath` or OpenAPI 3 `servers`, without
  /// a trailing slash. Empty when the API is served at the root.
  final List<String> basePaths;

  /// Lower-case host names the spec's servers name, without ports.
  final Set<String> hosts;

  factory OpenApiSpec.parse(String source, {String? sourceUrl}) {
    final Object? document;
    try {
      document = loadYaml(source, sourceUrl: sourceUrl == null ? null : Uri.file(sourceUrl));
    } on YamlException catch (e) {
      throw SpecException('Could not parse ${sourceUrl ?? 'the spec'}: ${e.message}');
    }
    final name = sourceUrl ?? 'The spec';
    if (document is! Map) throw SpecException('$name is not an OpenAPI document.');

    final (basePaths, hosts) = switch (document) {
      {'swagger': final String v} when v.startsWith('2.') => _swaggerServers(document),
      {'openapi': final String v} when v.startsWith('3.') => _openApiServers(document['servers']),
      _ => throw SpecException('$name is not an OpenAPI 3 or Swagger 2 document.'),
    };
    return OpenApiSpec(operations: _operations(document['paths']), basePaths: basePaths, hosts: hosts);
  }

  static Future<OpenApiSpec> load(String path) async {
    final String source;
    try {
      source = await File(path).readAsString();
    } on FileSystemException catch (e) {
      final reason = e.osError?.message ?? e.message;
      throw SpecException('Could not read $path: $reason');
    }
    return OpenApiSpec.parse(source, sourceUrl: path);
  }
}

const _methods = ['get', 'put', 'post', 'delete', 'options', 'head', 'patch', 'trace'];

List<SpecOperation> _operations(Object? paths) {
  if (paths is! Map) return const [];
  final operations = [
    for (final MapEntry(:key, :value) in paths.entries)
      if (key is String && value is Map)
        for (final method in _methods)
          if (value.containsKey(method)) SpecOperation(method.toUpperCase(), key),
  ];
  return operations..sort((a, b) {
    final byPath = a.path.compareTo(b.path);
    return byPath != 0 ? byPath : a.method.compareTo(b.method);
  });
}

(List<String>, Set<String>) _swaggerServers(Map<Object?, Object?> document) {
  final host = document['host'];
  return ([?_basePath(document['basePath'] as String? ?? '')], {if (host is String) ?parseHost(host)});
}

(List<String>, Set<String>) _openApiServers(Object? servers) {
  final basePaths = <String>{};
  final hosts = <String>{};
  if (servers is List) {
    for (final server in servers.whereType<Map>()) {
      final url = server['url'];
      if (url is! String) continue;
      final resolved = _substituteVariables(url, server['variables']);
      if (_absoluteUrl.firstMatch(resolved) case final match?) {
        if (parseHost(match.group(1)!) case final host?) hosts.add(host);
        if (_basePath(match.group(2)!) case final base?) basePaths.add(base);
      } else if (_basePath(resolved) case final base?) {
        basePaths.add(base);
      }
    }
  }
  return (basePaths.toList(), hosts);
}

final _absoluteUrl = RegExp(r'^[a-z][a-z0-9+.-]*://([^/?#]*)([^?#]*)', caseSensitive: false);

String _substituteVariables(String url, Object? variables) {
  if (variables is! Map) return url;
  return url.replaceAllMapped(RegExp(r'\{([^}]*)\}'), (m) {
    final variable = variables[m.group(1)];
    return variable is Map && variable['default'] != null ? '${variable['default']}' : m.group(0)!;
  });
}

/// `/api/v1/` gives `/api/v1`; `/`, `.` and an empty path give null.
String? _basePath(String path) {
  var base = path.trim();
  if (base == '.' || base.startsWith('./')) base = base.substring(1);
  base = base.replaceFirst(RegExp(r'/+$'), '');
  if (base.isEmpty) return null;
  return base.startsWith('/') ? base : '/$base';
}

/// The lower-case host name in a URL or authority: `https://API.example.com:8443/v1`
/// and `api.example.com` both give `api.example.com`. Null when there is no
/// host or it holds a placeholder such as `{env}`.
String? parseHost(String text) {
  final authority = _absoluteUrl.firstMatch(text)?.group(1) ?? text.split('/').first;
  final host = authority.split('@').last.replaceFirst(RegExp(r':\d*$'), '').toLowerCase();
  return host.isEmpty || host.contains('{') ? null : host;
}
