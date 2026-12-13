import 'dart:io';

import 'package:api_atlas/api_atlas.dart';
import 'package:api_atlas/src/lint/lint.dart';
import 'package:api_atlas/src/lint/report.dart';
import 'package:api_atlas/src/out/github.dart';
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

    test('renders markdown', () {
      final markdown = renderLintMarkdown(findings);
      expect(markdown, startsWith('### Lint findings\n\n3 errors · 6 warnings · 1 info\n'));
      expect(markdown, contains('| error | `insecure-http` | `lib/client.dart:6` +1 | http://staging.example.com'));
      expect(renderLintMarkdown(const []), '### Lint findings\n\nNo findings\n');
    });

    test('renders GitHub annotations relative to the repository', () {
      final prefix = githubPrefix(dir);
      expect(prefix, 'test/fixtures/lint');
      expect(renderLintGithub(findings, prefix: prefix).split('\n'), [
        '::error file=test/fixtures/lint/lib/client.dart,line=6,col=43,title=api_atlas insecure-http::'
            'http://staging.example.com is plain HTTP: anyone on the network can read and change its 2 calls.'
            '%0AFix: Use https://, and serve the backend over TLS if it is not already.%0AAlso at lib/client.dart:9.',
        '::error file=test/fixtures/lint/lib/client.dart,line=12,col=14,title=api_atlas secret-in-url::'
            'GET https://maps.example.com/v1/geocode sends `key` in the URL, where server and proxy logs and the '
            'browser history keep it.%0AFix: Send it in a header such as Authorization, or in the request body.',
        '::error file=test/fixtures/lint/lib/dio_client.dart,line=6,col=5,title=api_atlas secret-in-url::'
            'GET https://api.example.com/v1/session sends `password` in the URL, where server and proxy logs and the '
            'browser history keep it.%0AFix: Send it in a header such as Authorization, or in the request body.',
        '::warning file=test/fixtures/lint/lib/products_screen.dart,line=12,col=31,title=api_atlas call-in-build::'
            'GET http://staging.example.com/v1/health (lib/client.dart:6) is sent from build, which runs on every '
            'rebuild.%0AFix: Start it in initState or a Bloc, or keep the Future in a field and give that to the '
            'FutureBuilder.',
        '::warning file=test/fixtures/lint/lib/products_screen.dart,line=14,col=9,title=api_atlas call-in-build::'
            'GET http://10.0.2.2:8080/v1/ping (lib/client.dart:17) is sent from build, which runs on every rebuild.'
            '%0AFix: Start it in initState or a Bloc, or keep the Future in a field and give that to the '
            'FutureBuilder.',
        '::warning file=test/fixtures/lint/lib/sync.dart,line=5,col=11,title=api_atlas call-in-loop::'
            'GET http://staging.example.com/v1/products/{id} (lib/client.dart:9) is sent once per element of a '
            'loop.%0AFix: Fetch the elements in one request if the backend allows it, or cache by key.',
        '::warning file=test/fixtures/lint/lib/sync.dart,line=7,col=37,title=api_atlas call-in-loop::'
            'GET http://staging.example.com/v1/products/{id} (lib/client.dart:9) is sent once per element of a '
            'loop.%0AFix: Fetch the elements in one request if the backend allows it, or cache by key.',
        '::warning file=test/fixtures/lint/lib/client.dart,line=6,col=43,title=api_atlas dev-host::'
            'http://staging.example.com names a staging server, so a release build would send its 2 calls there.'
            '%0AFix: Read the base URL from the build flavor or --dart-define, or ignore the call if it is '
            'debug-only.%0AAlso at lib/client.dart:9.',
        '::warning file=test/fixtures/lint/lib/client.dart,line=17,col=42,title=api_atlas dev-host::'
            'http://10.0.2.2:8080 is a local or emulator address, so a release build would send its call there.'
            '%0AFix: Read the base URL from the build flavor or --dart-define, or ignore the call if it is '
            'debug-only.',
        '::notice file=test/fixtures/lint/lib/dio_client.dart,line=8,col=26,title=api_atlas duplicate-call::'
            'GET https://api.example.com/v1/config is sent from 3 places; a change to it has to be made in each.'
            '%0AFix: Send it from one repository or service method and call that.'
            '%0AAlso at lib/dio_client.dart:10, lib/dio_client.dart:12.',
        '',
      ]);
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
