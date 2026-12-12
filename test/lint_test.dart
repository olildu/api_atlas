import 'dart:io';

import 'package:api_atlas/api_atlas.dart';
import 'package:api_atlas/src/lint/lint.dart';
import 'package:api_atlas/src/lint/report.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  group('the lint fixture', () {
    final dir = p.join('test', 'fixtures', 'lint');
    late List<Finding> findings;

    setUpAll(() async {
      if (!File(p.join(dir, '.dart_tool', 'package_config.json')).existsSync()) {
        final result = await Process.run(Platform.resolvedExecutable, ['pub', 'get'], workingDirectory: dir);
        if (result.exitCode != 0) fail('dart pub get failed in $dir:\n${result.stderr}');
      }
      findings = lint(await scan(await loadWorkspace(dir), callerDepth: buildDepth));
    });

    List<String> found(String rule) => [
      for (final f in findings)
        if (f.rule == rule) '${f.location}',
    ];

    test('call-in-build: in build and a member build calls, not in onPressed', () {
      expect(found('call-in-build'), ['lib/products_screen.dart:12', 'lib/products_screen.dart:14']);
    });

    test('call-in-loop: a for body and a map callback, one call up', () {
      expect(found('call-in-loop'), ['lib/sync.dart:5', 'lib/sync.dart:7']);
    });

    test('insecure-http and dev-host: once per base URL', () {
      expect(found('insecure-http'), ['lib/client.dart:6']);
      expect(findings.firstWhere((f) => f.rule == 'insecure-http').also.single.line, 9);
      expect(found('dev-host'), ['lib/client.dart:6', 'lib/client.dart:17']);
    });

    test('secret-in-url: Uri query maps and Dio queryParameters, not ignored lines', () {
      expect(found('secret-in-url'), ['lib/client.dart:12', 'lib/dio_client.dart:6']);
    });

    test('duplicate-call: three places', () {
      final duplicate = findings.singleWhere((f) => f.rule == 'duplicate-call');
      expect(duplicate.severity, Severity.info);
      expect(duplicate.also, hasLength(2));
    });

    test('renders by severity and summarises', () {
      final text = renderLintText(findings);
      expect(text, startsWith('Errors  3\n'));
      expect(text.indexOf('Warnings  6'), lessThan(text.indexOf('Info  1')));
      expect(text, endsWith('3 errors · 6 warnings · 1 info\n'));
      expect(renderLintJson('/app', findings), contains('"rule": "secret-in-url"'));
    });
  });

  test('dev hosts', () {
    for (final host in [
      'localhost',
      '127.0.0.1',
      '10.0.2.2',
      'printer.local',
      'abc.ngrok-free.app',
      'staging.example.com',
      'api-staging.example.com',
      'dev.example.com',
      'api-dev.example.com',
      'test.example.com',
      'qa.api.example.com',
    ]) {
      expect(devHostReason(host), isNotNull, reason: host);
    }
    for (final host in ['api.example.com', 'api.example.dev', 'devices.example.com', 'latest.example.com']) {
      expect(devHostReason(host), isNull, reason: host);
    }
  });

  test('query names reach operations from URL strings', () {
    const op = Operation(
      method: 'GET',
      path: '/v1/orders',
      client: 'http',
      location: SourceLocation('lib/a.dart', 1, 1),
      confidence: Confidence.resolved,
      query: ['access_token'],
    );
    final inventory = Inventory(
      root: '/app',
      operations: const [op],
      stats: const ScanStats(files: 1, filesResolved: 1, rounds: 1, wrappers: 0, elapsed: Duration.zero),
    );
    expect(lint(inventory).single.rule, 'secret-in-url');
    expect(Operation.fromJson(op.toJson()).query, ['access_token']);
  });
}
