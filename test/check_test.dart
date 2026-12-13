import 'dart:convert';
import 'dart:io';

import 'package:api_atlas/api_atlas.dart';
import 'package:api_atlas/src/check/contract.dart';
import 'package:api_atlas/src/check/openapi.dart';
import 'package:api_atlas/src/check/report.dart';
import 'package:api_atlas/src/cli/console.dart';
import 'package:api_atlas/src/cli/runner.dart';
import 'package:test/test.dart';

Operation call(
  String method,
  String path, {
  String? baseUrl,
  Confidence confidence = Confidence.resolved,
  String file = 'lib/api.dart',
  int line = 1,
}) => Operation(
  method: method,
  path: path,
  baseUrl: baseUrl,
  client: 'dio',
  location: SourceLocation(file, line, 1),
  confidence: confidence,
  expression: confidence == Confidence.heuristic ? 'url' : null,
);

Inventory inventoryOf(List<Operation> operations) => Inventory(
  root: '/work/shop_app',
  operations: operations,
  stats: const ScanStats(files: 1, filesResolved: 1, rounds: 1, wrappers: 0, elapsed: Duration.zero),
);

void main() {
  group('pathsMatch', () {
    test('matches literal segments exactly', () {
      expect(pathsMatch('/users/me', '/users/me'), isTrue);
      expect(pathsMatch('/users/me', '/users/you'), isFalse);
      expect(pathsMatch('/users', '/users/me'), isFalse);
    });

    test('lets a placeholder on either side match any segment', () {
      expect(pathsMatch('/users/{id}', '/users/me'), isTrue);
      expect(pathsMatch('/users/42', '/users/{userId}'), isTrue);
      expect(pathsMatch('/users/{a}', '/users/{b}'), isTrue);
      expect(pathsMatch('/users/{id}/posts', '/users/{id}/likes'), isFalse);
    });

    test('matches placeholders inside a segment', () {
      expect(pathsMatch('/files/report.pdf', '/files/{name}.pdf'), isTrue);
      expect(pathsMatch('/files/{id}.pdf', '/files/{name}.pdf'), isTrue);
      expect(pathsMatch('/files/report.txt', '/files/{name}.pdf'), isFalse);
    });

    test('ignores a trailing slash', () {
      expect(pathsMatch('/orders/', '/orders'), isTrue);
      expect(pathsMatch('/orders', '/orders/'), isTrue);
      expect(pathsMatch('/', '/'), isTrue);
    });
  });

  group('OpenApiSpec', () {
    test('reads OpenAPI 3 YAML with server variables', () async {
      final spec = await OpenApiSpec.load('test/check/openapi3.yaml');
      expect(spec.basePaths, ['/v2', '/internal']);
      expect(spec.hosts, {'api.shop.example.com'});
      expect(spec.operations.map((o) => o.key), [
        'GET /admin/metrics',
        'GET /files/{name}.pdf',
        'GET /orders',
        'POST /orders',
        'DELETE /orders/{orderId}/',
        'GET /orders/{orderId}/',
        'GET /users/me',
        'GET /users/{id}',
        'POST /users/{id}/avatar',
      ]);
    });

    test('reads Swagger 2 JSON with a base path', () async {
      final spec = await OpenApiSpec.load('test/check/swagger2.json');
      expect(spec.basePaths, ['/api/v1']);
      expect(spec.hosts, {'legacy.example.com'});
      expect(spec.operations.map((o) => o.key), ['HEAD /health/', 'GET /items', 'POST /items', 'PUT /items/{id}']);
    });

    test('keeps unset server variables as placeholders', () {
      final spec = OpenApiSpec.parse('''
openapi: 3.1.0
servers:
  - url: https://{env}.example.com/api/
paths: {}
''');
      expect(spec.basePaths, ['/api']);
      expect(spec.hosts, isEmpty);
    });

    test('rejects documents that are not OpenAPI', () {
      expect(() => OpenApiSpec.parse('name: app'), throwsA(isA<SpecException>()));
      expect(() => OpenApiSpec.parse('openapi: [3'), throwsA(isA<SpecException>()));
    });

    test('reports a missing file', () {
      expect(
        OpenApiSpec.load('test/check/missing.yaml'),
        throwsA(isA<SpecException>().having((e) => e.message, 'message', contains('missing.yaml'))),
      );
    });
  });

  group('checkContract', () {
    late OpenApiSpec spec;

    setUp(() async => spec = await OpenApiSpec.load('test/check/openapi3.yaml'));

    test('matches paths with and without the base path', () {
      final report = checkContract(
        inventoryOf([
          call('GET', '/orders'),
          call('GET', '/v2/orders/{id}'),
          call('DELETE', '/internal/orders/42/'),
          call('GET', '/files/{id}.pdf'),
        ]),
        spec,
      );
      expect(report.matched, hasLength(4));
      expect(report.hasProblems, isFalse);
    });

    test('reports calls the spec does not serve', () {
      final report = checkContract(inventoryOf([call('GET', '/v2/orders/{id}/receipt')]), spec);
      expect(report.notInSpec.single.path, '/v2/orders/{id}/receipt');
      expect(report.hasProblems, isTrue);
    });

    test('reports method mismatches with the allowed methods', () {
      final report = checkContract(inventoryOf([call('PUT', '/users/{id}/avatar'), call('PATCH', '/orders')]), spec);
      expect(report.methodMismatches.map((m) => '${m.operation.method}: ${m.allowed.join(' ')}'), [
        'PUT: POST',
        'PATCH: GET POST',
      ]);
    });

    test('lists spec operations no call matches, preferring literal matches', () {
      final report = checkContract(inventoryOf([call('GET', '/users/me'), call('GET', '/orders')]), spec);
      expect(report.unused.map((o) => o.key), [
        'GET /admin/metrics',
        'GET /files/{name}.pdf',
        'POST /orders',
        'DELETE /orders/{orderId}/',
        'GET /orders/{orderId}/',
        'GET /users/{id}',
        'POST /users/{id}/avatar',
      ]);
    });

    test('leaves heuristic calls unchecked', () {
      final report = checkContract(inventoryOf([call('GET', '/nowhere/{x}', confidence: Confidence.heuristic)]), spec);
      expect(report.unchecked, hasLength(1));
      expect(report.checked, 0);
      expect(report.hasProblems, isFalse);
    });

    test('skips calls to other hosts when both hosts are known', () {
      final report = checkContract(
        inventoryOf([
          call('GET', '/collect', baseUrl: 'https://analytics.example.org'),
          call('GET', '/thing', baseUrl: '{baseUrl}'),
          call('GET', '/v2/orders', baseUrl: 'https://API.shop.example.com:443'),
        ]),
        spec,
      );
      expect(report.external.single.path, '/collect');
      expect(report.notInSpec.single.path, '/thing');
      expect(report.matched.single.path, '/v2/orders');

      final overridden = checkContract(
        inventoryOf([call('GET', '/collect', baseUrl: 'https://analytics.example.org')]),
        spec,
        hosts: {'analytics.example.org'},
      );
      expect(overridden.external, isEmpty);
      expect(overridden.notInSpec, hasLength(1));
    });

    test('checks Swagger 2 paths under the base path', () async {
      final swagger = await OpenApiSpec.load('test/check/swagger2.json');
      final report = checkContract(
        inventoryOf([call('PUT', '/api/v1/items/7'), call('HEAD', '/api/v1/health'), call('GET', '/items/')]),
        swagger,
      );
      expect(report.matched, hasLength(3));
      expect(report.unused.map((o) => o.key), ['POST /items']);
    });
  });

  group('report', () {
    final report = checkContract(
      inventoryOf([
        call('GET', '/v2/orders/{id}/receipt', file: 'lib/orders/receipt_service.dart', line: 18),
        call('PUT', '/users/{id}/avatar', file: 'lib/profile/avatar_api.dart', line: 31),
        call('GET', '/orders'),
        call('GET', '/{x}', confidence: Confidence.heuristic, file: 'lib/misc.dart', line: 4),
      ]),
      OpenApiSpec.parse('''
openapi: 3.0.0
paths:
  /orders: {get: {}}
  /users/{id}/avatar: {post: {}}
  /admin/metrics: {get: {}}
'''),
    );

    test('prints text', () {
      expect(renderCheckText(report), '''
✗ Not in spec
  GET    /v2/orders/{id}/receipt   lib/orders/receipt_service.dart:18
! Method mismatch
  PUT    /users/{id}/avatar        spec allows POST
         lib/profile/avatar_api.dart:31
· In spec, never called (2)
  GET /admin/metrics   POST /users/{id}/avatar
? Couldn't check (1)
  GET    lib/misc.dart:4  url
1 of 3 app calls match the spec · 1 couldn't be checked
''');
    });

    test('wraps unused operations', () {
      final many = checkContract(
        inventoryOf(const []),
        OpenApiSpec.parse('{"swagger": "2.0", "paths": {"/aaaaaaaa": {"get": {}, "post": {}, "put": {}}}}'),
      );
      expect(renderCheckText(many, width: 40), '''
· In spec, never called (3)
  GET /aaaaaaaa   POST /aaaaaaaa
  PUT /aaaaaaaa
0 of 0 app calls match the spec
''');
    });

    test('prints markdown tables', () {
      final markdown = renderCheckMarkdown(report);
      expect(markdown, startsWith('# API contract check: shop_app\n'));
      expect(markdown, contains('| GET | `/v2/orders/{id}/receipt` | `lib/orders/receipt_service.dart:18` |'));
      expect(markdown, contains('| PUT | `/users/{id}/avatar` | POST | `lib/profile/avatar_api.dart:31` |'));
      expect(markdown, contains('| GET | `/admin/metrics` |'));
    });

    test('prints versioned JSON', () {
      final json = jsonDecode(renderCheckJson(report, spec: 'api.yaml')) as Map<String, Object?>;
      expect(json['schema'], checkSchemaVersion);
      expect(json['spec'], 'api.yaml');
      expect((json['notInSpec'] as List).single, containsPair('path', '/v2/orders/{id}/receipt'));
      expect((json['methodMismatch'] as List).single, containsPair('allowed', ['POST']));
      expect(json['unused'], [
        {'method': 'GET', 'path': '/admin/metrics'},
        {'method': 'POST', 'path': '/users/{id}/avatar'},
      ]);
    });
  });

  group('check command', () {
    late StringBuffer out;
    late StringBuffer err;

    setUp(() {
      out = StringBuffer();
      err = StringBuffer();
    });

    Future<int> run(List<String> args, List<Operation> operations) => AtlasRunner(
      console: Console(out: out, err: err),
      scanner: (path) async => inventoryOf(operations),
    ).run(args);

    test('exits 0 when every call matches', () async {
      expect(await run(['check', '--openapi', 'test/check/openapi3.yaml'], [call('GET', '/v2/orders')]), 0);
      expect(
        out.toString(),
        '· In spec, never called (8)\n'
        '  GET /admin/metrics   GET /files/{name}.pdf   POST /orders   DELETE /orders/{orderId}/\n'
        '  GET /orders/{orderId}/   GET /users/me   GET /users/{id}   POST /users/{id}/avatar\n'
        '1 of 1 app call matches the spec\n',
      );
      expect(err.toString(), isEmpty);
    });

    test('exits 1 when a call is not in the spec', () async {
      expect(await run(['check', 'app', '--openapi', 'test/check/openapi3.yaml', '--json'], [call('GET', '/nope')]), 1);
      final json = jsonDecode(out.toString()) as Map<String, Object?>;
      expect(json['notInSpec'], hasLength(1));
    });

    test('writes markdown to --output', () async {
      final dir = await Directory.systemTemp.createTemp('api_atlas_check');
      addTearDown(() => dir.delete(recursive: true));
      final file = '${dir.path}/check.md';

      final args = ['check', '--openapi', 'test/check/swagger2.json', '--md', '-o', file];
      expect(await run(args, [call('POST', '/api/v1/items/{id}')]), 1);
      expect(out.toString(), isEmpty);
      expect(File(file).readAsStringSync(), contains('| POST | `/api/v1/items/{id}` | PUT |'));
    });

    test('prints GitHub annotations, and spec operations nobody calls in one notice', () async {
      final calls = [call('GET', '/nope', line: 4), call('PUT', '/users/me', file: 'lib/users.dart', line: 9)];
      expect(await run(['check', '--openapi', 'test/check/openapi3.yaml', '--format', 'github'], calls), 1);
      expect(out.toString().split('\n'), [
        '::error file=lib/api.dart,line=4,col=1,title=api_atlas check::GET /nope is not in the spec.',
        '::error file=lib/users.dart,line=9,col=1,title=api_atlas check::PUT /users/me: the spec allows GET on this path.',
        '::notice title=api_atlas check::In the spec, never called (9): GET /admin/metrics, GET /files/{name}.pdf, '
            'GET /orders, POST /orders, DELETE /orders/{orderId}/, GET /orders/{orderId}/, GET /users/me, GET /users/{id}, '
            'POST /users/{id}/avatar',
        '',
      ]);
    });

    test('rejects --format with --json or --md', () async {
      expect(await run(['check', '--openapi', 'x.yaml', '--format', 'github', '--md'], const []), 64);
      expect(err.toString(), contains('Use only one of --format, --json and --md.'));
    });

    test('needs --openapi', () async {
      expect(await run(['check'], const []), 64);
      expect(err.toString(), contains('--openapi'));
    });

    test('rejects --json with --md', () async {
      expect(await run(['check', '--openapi', 'x.yaml', '--json', '--md'], const []), 64);
    });

    test('exits 66 for a missing or unreadable spec', () async {
      expect(await run(['check', '--openapi', 'test/check/missing.yaml'], const []), 66);
      expect(err.toString(), contains('Could not read test/check/missing.yaml'));

      err.clear();
      expect(await run(['check', '--openapi', 'pubspec.yaml'], const []), 66);
      expect(err.toString(), contains('not an OpenAPI 3 or Swagger 2 document'));
      expect(out.toString(), isEmpty);
    });

    test('skips calls to hosts other than --host', () async {
      final calls = [call('GET', '/nope', baseUrl: 'https://cdn.example.com')];
      expect(await run(['check', '--openapi', 'test/check/swagger2.json', '--host', 'legacy.example.com'], calls), 0);
      expect(out.toString(), endsWith('0 of 0 app calls match the spec · 1 to other hosts\n'));
    });
  });
}
