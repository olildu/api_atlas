import 'dart:convert';
import 'dart:io';

import 'package:api_atlas/api_atlas.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

final _fixturesDir = p.join('test', 'fixtures');

void main() {
  final fixtures = Directory(_fixturesDir).listSync().whereType<Directory>().map((d) => d.path).toList()..sort();

  setUpAll(() async {
    for (final dir in fixtures) {
      if (File(p.join(dir, '.dart_tool', 'package_config.json')).existsSync()) continue;
      final result = await Process.run(Platform.resolvedExecutable, ['pub', 'get'], workingDirectory: dir);
      if (result.exitCode != 0) {
        fail('dart pub get failed in $dir:\n${result.stdout}\n${result.stderr}');
      }
    }
  });

  for (final dir in fixtures) {
    test(p.basename(dir), () async {
      final expected = _loadExpected(dir);
      final inventory = await scan(await loadWorkspace(dir));
      final found = inventory.operations.toList();
      if (_loadExpectedWrappers(dir) case final wrappers?) {
        expect([for (final w in inventory.wrappers) _wrapperJson(w)], wrappers);
      }

      final missing = <_Expected>[];
      for (final want in expected) {
        final index = found.indexWhere(want.matches);
        if (index == -1) {
          missing.add(want);
        } else {
          found.removeAt(index);
        }
      }

      if (missing.isEmpty && found.isEmpty) return;
      final report = StringBuffer();
      if (missing.isNotEmpty) {
        report.writeln('Missing:');
        for (final want in missing) {
          report.writeln('  $want');
          final near = inventory.operations.where((o) => o.location.path == want.file && o.location.line == want.line);
          for (final o in near) {
            report.writeln('    found here instead: ${_describe(o)}');
          }
        }
      }
      if (found.isNotEmpty) {
        report.writeln('Unexpected:');
        for (final o in found) {
          report.writeln('  ${_describe(o)}');
        }
      }
      fail(report.toString());
    });
  }
}

bool _sameList(List<String> a, List<String> b) =>
    a.length == b.length && Iterable.generate(a.length).every((i) => a[i] == b[i]);

String _describe(Operation o) => [
  '${o.method} ${o.path}',
  '${o.location}',
  o.confidence.name,
  if (o.via.isNotEmpty) 'via ${o.via.join(' > ')}',
  if (o.expression != null) 'from `${o.expression}`',
].join('  ');

/// Reads `expected.json`: either a list of operations, or an object with
/// `operations` and a `later` list of expectations for features not built yet.
List<_Expected> _loadExpected(String dir) {
  final json = jsonDecode(File(p.join(dir, 'expected.json')).readAsStringSync());
  final operations = json is Map<String, Object?> ? json['operations'] as List : json as List;
  return [for (final o in operations) _Expected.fromJson(o as Map<String, Object?>)];
}

/// The `wrappers` of `expected.json`, when it lists them: every one, in
/// order, as [_wrapperJson] writes them.
List<Object?>? _loadExpectedWrappers(String dir) {
  final json = jsonDecode(File(p.join(dir, 'expected.json')).readAsStringSync());
  return json is Map<String, Object?> ? json['wrappers'] as List? : null;
}

Map<String, Object?> _wrapperJson(WrapperDeclaration w) => {
  'name': w.name,
  'file': w.location.path,
  'line': w.location.line,
  'column': w.location.column,
  'operations': w.operations,
};

class _Expected {
  _Expected.fromJson(Map<String, Object?> json)
    : method = json['method'] as String,
      path = json['path'] as String?,
      file = json['file'] as String,
      line = json['line'] as int,
      confidence = Confidence.values.byName(json['confidence'] as String),
      via = (json['via'] as List?)?.cast<String>(),
      baseUrl = json['baseUrl'] as String?,
      checksBaseUrl = json.containsKey('baseUrl'),
      query = (json['query'] as List?)?.cast<String>();

  final String method;

  /// Null when the path can't be known statically; only the rest is checked.
  final String? path;

  final String file;
  final int line;
  final Confidence confidence;

  /// Checked only when given.
  final List<String>? via;

  /// Checked only when given. Given as null, there must be none.
  final String? baseUrl;
  final bool checksBaseUrl;

  /// Checked only when given.
  final List<String>? query;

  bool matches(Operation o) =>
      o.method == method &&
      (path == null || o.path == path) &&
      o.location.path == file &&
      o.location.line == line &&
      o.confidence == confidence &&
      (via == null || _sameList(o.via, via!)) &&
      (!checksBaseUrl || o.baseUrl == baseUrl) &&
      (query == null || _sameList(o.query, query!));

  @override
  String toString() => [
    '$method ${path ?? '<any path>'}',
    '$file:$line',
    confidence.name,
    if (via != null) 'via ${via!.join(' > ')}',
    if (checksBaseUrl) 'base ${baseUrl ?? 'none'}',
    if (query != null) 'query ${query!.join('&')}',
  ].join('  ');
}
