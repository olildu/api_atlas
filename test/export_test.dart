import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:api_atlas/src/cli/console.dart';
import 'package:api_atlas/src/cli/runner.dart';
import 'package:api_atlas/src/export/calls.dart';
import 'package:api_atlas/src/export/http_file.dart';
import 'package:api_atlas/src/export/mock_client.dart';
import 'package:api_atlas/src/export/postman.dart';
import 'package:api_atlas/src/inventory/inventory.dart';
import 'package:api_atlas/src/inventory/operation.dart';
import 'package:test/test.dart';

Operation _rest(String method, String path, String file, int line, {String? baseUrl}) => Operation(
  method: method,
  path: path,
  baseUrl: baseUrl,
  client: 'dio',
  location: SourceLocation(file, line, 5),
  confidence: Confidence.resolved,
);

final _inventory = Inventory(
  root: '/work/shop_app',
  operations: [
    _rest('POST', '/orders', 'lib/orders.dart', 8, baseUrl: '{BASE_API_URL}'),
    _rest('DELETE', '/orders/{orderId}', 'lib/orders.dart', 14),
    _rest('GET', '/users/{id}', 'lib/users.dart', 12, baseUrl: 'https://api.example.com'),
    _rest('GET', '/users/{id}', 'lib/profile.dart', 30, baseUrl: 'https://api.example.com'),
    _rest('GET', '/users/me', 'lib/users.dart', 20, baseUrl: 'https://api.example.com'),
    _rest('GET', '/status', 'lib/status.dart', 3, baseUrl: 'https://status.example.org'),
    const Operation(
      method: 'QUERY',
      path: 'me',
      baseUrl: 'https://api.example.com/graphql',
      client: 'graphql',
      location: SourceLocation('lib/account.dart', 6, 3),
      confidence: Confidence.resolved,
      fields: ['me'],
      document: 'query me {me{id name}}',
    ),
    const Operation(
      method: 'GET',
      path: '',
      client: 'http',
      location: SourceLocation('lib/feed.dart', 40, 7),
      confidence: Confidence.heuristic,
      expression: "page['next']",
    ),
  ],
  stats: const ScanStats(files: 6, filesResolved: 6, rounds: 1, wrappers: 1, elapsed: Duration.zero),
);

void main() {
  final export = Export.of(_inventory);

  group('sdk', () {
    final sdk = Export.of(
      Inventory(
        root: '/work/shop_app',
        operations: [
          _rest('GET', '/status', 'lib/status.dart', 3, baseUrl: 'https://status.example.org'),
          const Operation(
            method: 'GET',
            path: 'users/{id}',
            client: 'firestore',
            location: SourceLocation('lib/users.dart', 4, 3),
            confidence: Confidence.resolved,
          ),
        ],
        stats: const ScanStats(files: 2, filesResolved: 2, rounds: 1, wrappers: 0, elapsed: Duration.zero),
      ),
    );

    test('calls through a backend SDK are written as comments only', () {
      expect(sdk.calls.map((c) => c.title), ['GET /status']);
      expect(sdk.sdk.single.path, 'users/{id}');
      final lines = [
        '# Not exported: sent through a backend SDK, not as plain HTTP.',
        '# GET firestore:users/{id} lib/users.dart:4',
      ];
      expect(renderHttpFile(sdk), contains(lines.join('\n')));
      expect(renderMockClient(sdk), contains('// GET firestore:users/{id} lib/users.dart:4'));
      expect(renderPostman(sdk), contains('- GET firestore:users/{id} lib/users.dart:4'));
    });
  });

  group('calls', () {
    test('exports each call once and keeps the unresolved ones apart', () {
      expect(export.name, 'shop_app');
      expect(export.calls.map((c) => c.title), [
        'POST /orders',
        'DELETE /orders/{orderId}',
        'GET /users/{id}',
        'GET /users/me',
        'GET /status',
        'QUERY me',
      ]);
      final user = export.calls.firstWhere((c) => c.title == 'GET /users/{id}');
      expect(user.sites.map((o) => '${o.location}'), ['lib/users.dart:12', 'lib/profile.dart:30']);
      expect(export.unresolved.single.location.path, 'lib/feed.dart');
    });

    test('names a variable for each base URL and path parameter', () {
      expect(export.variables, {
        'BASE_API_URL': '',
        'baseUrl': '',
        'apiExample': 'https://api.example.com',
        'statusExample': 'https://status.example.org',
        'graphqlEndpoint': 'https://api.example.com/graphql',
        'orderId': '',
        'id': '',
      });
      expect(export.calls.map((c) => c.url).take(3), [
        '{{BASE_API_URL}}/orders',
        '{{baseUrl}}/orders/{{orderId}}',
        '{{apiExample}}/users/{{id}}',
      ]);
    });

    test('turns placeholders in a base URL into variables', () {
      final regional = Export.of(
        Inventory(
          root: '/work/app',
          operations: [
            _rest('GET', '/a', 'lib/a.dart', 1, baseUrl: 'https://{region}.example.com'),
            _rest('GET', '/b', 'lib/b.dart', 1, baseUrl: 'https://{region}.example.com:8443'),
          ],
          stats: _inventory.stats,
        ),
      );
      expect(regional.variables, {
        'regionExample': 'https://{{region}}.example.com',
        'regionExample2': 'https://{{region}}.example.com:8443',
        'region': '',
      });
    });
  });

  group('http', () {
    final text = renderHttpFile(export);

    test('puts the variables first', () {
      expect(
        text,
        startsWith(
          '# Backend calls in shop_app, exported by api_atlas.\n'
          '# Fill in the empty variables before sending.\n'
          '\n'
          '@BASE_API_URL =\n'
          '@baseUrl =\n'
          '@apiExample = https://api.example.com\n'
          '@statusExample = https://status.example.org\n'
          '@graphqlEndpoint = https://api.example.com/graphql\n'
          '@orderId =\n'
          '@id =\n',
        ),
      );
    });

    test('writes one request per call with every place it is made from', () {
      expect(
        text,
        contains(
          '### GET /users/{id}\n'
          '# lib/users.dart:12\n'
          '# lib/profile.dart:30\n'
          'GET {{apiExample}}/users/{{id}}\n',
        ),
      );
      expect('### GET /users/{id}'.allMatches(text), hasLength(1));
      expect(
        text,
        contains(
          '### POST /orders\n'
          '# lib/orders.dart:8\n'
          'POST {{BASE_API_URL}}/orders\n'
          'Content-Type: application/json\n'
          '\n'
          '{}\n',
        ),
      );
    });

    test('posts GraphQL documents to the endpoint', () {
      final start = text.indexOf('### QUERY me');
      final block = text.substring(start, text.indexOf('###', start + 3)).trim().split('\n');
      expect(block.take(4), [
        '### QUERY me',
        '# lib/account.dart:6',
        'POST {{graphqlEndpoint}}',
        'Content-Type: application/json',
      ]);
      final body = jsonDecode(block.skip(5).join('\n'));
      expect(body, {'query': 'query me {me{id name}}', 'variables': <String, Object?>{}});
    });

    test('lists unresolved calls as comments after a separator', () {
      expect(
        text,
        endsWith(
          '\n###\n'
          '# Not exported: the method or URL is only known at runtime.\n'
          "# GET lib/feed.dart:40  page['next']\n",
        ),
      );
    });
  });

  group('postman', () {
    final collection = jsonDecode(renderPostman(export)) as Map<String, Object?>;
    final folders = collection['item'] as List;

    Map<String, Object?> request(String name) {
      for (final folder in folders) {
        for (final item in (folder as Map)['item'] as List) {
          if ((item as Map)['name'] == name) return item['request'] as Map<String, Object?>;
        }
      }
      throw StateError('No request $name');
    }

    test('is a v2.1 collection with a folder per backend', () {
      final info = collection['info'] as Map;
      expect(info['schema'], 'https://schema.getpostman.com/json/collection/v2.1.0/collection.json');
      expect(info['name'], 'shop_app');
      expect(folders.map((f) => (f as Map)['name']), [
        '{BASE_API_URL}',
        'Base URL set at runtime',
        'https://api.example.com',
        'https://status.example.org',
        'GraphQL https://api.example.com/graphql',
      ]);
      expect(((folders[2] as Map)['item'] as List).map((i) => (i as Map)['name']), [
        'GET /users/{id}',
        'GET /users/me',
      ]);
    });

    test('uses collection variables for base URLs and path parameters', () {
      expect(collection['variable'], contains(equals({'key': 'apiExample', 'value': 'https://api.example.com'})));
      expect(collection['variable'], contains(equals({'key': 'id', 'value': ''})));
      final user = request('GET /users/{id}');
      expect(user['method'], 'GET');
      expect(user['url'], {
        'raw': '{{apiExample}}/users/{{id}}',
        'host': ['{{apiExample}}'],
        'path': ['users', '{{id}}'],
      });
      expect(user['description'], 'Called from lib/users.dart:12, lib/profile.dart:30.');
      expect((request('POST /orders')['body'] as Map)['mode'], 'raw');
    });

    test("uses Postman's GraphQL body mode", () {
      final me = request('QUERY me');
      expect(me['method'], 'POST');
      expect(me['body'], {
        'mode': 'graphql',
        'graphql': {'query': 'query me {me{id name}}', 'variables': '{}'},
      });
      expect((me['url'] as Map)['raw'], '{{graphqlEndpoint}}');
    });

    test('names unresolved calls in the description', () {
      expect((collection['info'] as Map)['description'], endsWith("\n- GET lib/feed.dart:40  page['next']"));
    });
  });

  group('mock', () {
    final source = renderMockClient(export);

    test('has a route per REST call, literal paths first', () {
      expect(mockRouteCount(export), 5);
      expect(RegExp(r"^    r'(.*)',$", multiLine: true).allMatches(source).map((m) => m[1]), [
        r'^GET /users/me/?$',
        r'^GET /status/?$',
        r'^POST (?:/.*)?/orders/?$',
        r'^GET /users/[^/]+/?$',
        r'^DELETE (?:/.*)?/orders/[^/]+/?$',
      ]);
      expect(source, contains('    // TODO: response for GET /users/{id}\n'));
      expect(source, contains('// GraphQL operations (1) are not mocked.'));
      expect(source, endsWith("// GET lib/feed.dart:40  page['next']\n"));
    });

    test('parses', () {
      expect(parseString(content: source).errors, isEmpty);
      expect(parseString(content: renderMockClient(Export.of(_empty))).errors, isEmpty);
    });

    test('is formatted, analyzes cleanly and answers the calls it lists', () async {
      final dir = await Directory.systemTemp.createTemp('api_atlas_mock');
      addTearDown(() => dir.delete(recursive: true));
      File(
        '${dir.path}/pubspec.yaml',
      ).writeAsStringSync('name: mock_check\nenvironment:\n  sdk: ^3.7.0\ndependencies:\n  http: ^1.0.0\n');
      File('${dir.path}/lib/mock_backend.dart')
        ..createSync(recursive: true)
        ..writeAsStringSync(source);
      File('${dir.path}/bin/main.dart')
        ..createSync(recursive: true)
        ..writeAsStringSync('''
import 'package:mock_check/mock_backend.dart';

Future<void> main() async {
  final client = mockBackend();
  for (final url in [
    'https://api.example.com/users/7',
    'https://api.example.com/users/me/',
    'https://other.example.net/v2/orders',
    'https://api.example.com/missing',
  ]) {
    final response = await client.get(Uri.parse(url));
    print('\${response.statusCode} \${response.body}');
  }
  print((await client.delete(Uri.parse('https://api.example.com/orders/9'))).statusCode);
}
''');

      Future<ProcessResult> dart(List<String> args) =>
          Process.run(Platform.resolvedExecutable, args, workingDirectory: dir.path);
      final get = await dart(['pub', 'get', '--offline']);
      if (get.exitCode != 0) {
        markTestSkipped('package:http is not in the pub cache: ${get.stderr}');
        return;
      }
      final format = await dart(['format', '--output=none', '--set-exit-if-changed', 'lib']);
      expect(format.exitCode, 0, reason: '${format.stdout}');
      final analyze = await dart(['analyze', '--fatal-infos']);
      expect(analyze.exitCode, 0, reason: '${analyze.stdout}');
      final run = await dart(['run', 'bin/main.dart']);
      expect(run.exitCode, 0, reason: '${run.stderr}');
      expect(LineSplitter.split('${run.stdout}'), [
        '200 {}',
        '200 {}',
        '404 No mock for GET https://other.example.net/v2/orders',
        '404 No mock for GET https://api.example.com/missing',
        '200',
      ]);
    }, timeout: const Timeout(Duration(minutes: 2)));
  });

  group('cli', () {
    late StringBuffer out;
    late StringBuffer err;

    setUp(() {
      out = StringBuffer();
      err = StringBuffer();
    });

    Future<int> run(List<String> args, {bool terminal = false}) => AtlasRunner(
      console: Console(out: out, err: err, errIsTerminal: terminal),
      scanner: (path) async => _inventory,
    ).run(args);

    test('prints to stdout', () async {
      expect(await run(['export', '--format', 'http', 'app']), 0);
      expect(out.toString(), renderHttpFile(export));
      expect(err.toString(), isEmpty);
    });

    test('writes to --output and says what it wrote', () async {
      final dir = await Directory.systemTemp.createTemp('api_atlas_export');
      addTearDown(() => dir.delete(recursive: true));
      final file = '${dir.path}/shop.postman_collection.json';

      expect(await run(['export', '--format', 'postman', '-o', file], terminal: true), 0);
      expect(out.toString(), isEmpty);
      expect(File(file).readAsStringSync(), renderPostman(export));
      expect(err.toString(), 'Wrote 6 requests and 1 unresolved call in the description to $file.\n');

      err.clear();
      expect(await run(['export', '--format', 'mock', '-o', '${dir.path}/mock.dart'], terminal: true), 0);
      expect(err.toString(), 'Wrote 5 routes and 1 unresolved call as comments to ${dir.path}/mock.dart.\n');
    });

    test('needs a known format', () async {
      expect(await run(['export']), 64);
      expect(err.toString(), contains('Choose a format with --format'));
      err.clear();
      expect(await run(['export', '--format', 'curl']), 64);
      expect(out.toString(), isEmpty);
    });
  });
}

final _empty = Inventory(root: '/work/empty', operations: const [], stats: _inventory.stats);
