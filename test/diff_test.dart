import 'dart:io';

import 'package:api_atlas/api_atlas.dart';
import 'package:api_atlas/src/clients/graphql_document.dart';
import 'package:api_atlas/src/diff/base_ref.dart';
import 'package:api_atlas/src/diff/diff.dart';
import 'package:api_atlas/src/diff/render.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

Operation _op(String method, String path, {String enclosing = 'Api.call', int line = 1}) => Operation(
  method: method,
  path: path,
  client: 'http',
  location: SourceLocation('lib/api.dart', line, 1),
  confidence: Confidence.resolved,
  enclosing: enclosing,
);

Operation _gql(String type, String name, String document) => Operation(
  method: type,
  path: name,
  client: 'graphql',
  location: const SourceLocation('lib/user_service.dart', 6, 1),
  confidence: Confidence.resolved,
  document: document,
);

Inventory _inventory(List<Operation> operations) => Inventory(
  root: '/app',
  operations: operations,
  stats: const ScanStats(files: 1, filesResolved: 1, rounds: 1, wrappers: 0, elapsed: Duration.zero),
);

void main() {
  group('InventoryDiff', () {
    test('ignores calls that only moved', () {
      final diff = InventoryDiff.between(
        _inventory([_op('GET', '/users', line: 3)]),
        _inventory([_op('GET', '/users', line: 40)]),
      );
      expect(diff.isEmpty, isTrue);
      expect(renderDiffMarkdown(diff), isEmpty);
    });

    test('pairs one removal and one addition in the same function as a change', () {
      final diff = InventoryDiff.between(
        _inventory([
          _op('GET', '/v1/orders', enclosing: 'Orders.list'),
          _op('DELETE', '/cart', enclosing: 'Cart.clear'),
        ]),
        _inventory([
          _op('GET', '/v2/orders', enclosing: 'Orders.list'),
          _op('POST', '/v2/orders', enclosing: 'Orders.add'),
        ]),
      );
      expect(diff.changed.map((c) => (c.$1.path, c.$2.path)), [('/v1/orders', '/v2/orders')]);
      expect(diff.added.map((o) => o.key), ['POST /v2/orders']);
      expect(diff.removed.map((o) => o.key), ['DELETE /cart']);
    });

    test('keeps additions separate when a function gained several calls', () {
      final diff = InventoryDiff.between(
        _inventory([_op('GET', '/a', enclosing: 'Sync.run')]),
        _inventory([_op('GET', '/b', enclosing: 'Sync.run'), _op('GET', '/c', enclosing: 'Sync.run')]),
      );
      expect(diff.changed, isEmpty);
      expect(diff.added, hasLength(2));
      expect(diff.removed, hasLength(1));
    });

    test('a GraphQL document that selects other fields is a change', () {
      final diff = InventoryDiff.between(
        _inventory([_gql('QUERY', 'me', 'query me { me { id name } }')]),
        _inventory([_gql('QUERY', 'me', 'query me { me { id email owner { id } } }')]),
      );
      expect(diff.changed, hasLength(1));
      expect(renderDiffText(diff), contains('QUERY me: +me.email +me.owner -me.name'));
      expect(renderDiffMarkdown(diff), contains('`QUERY me`: +me.email'));
    });

    test('a GraphQL document that only changed its layout or comments is not a change', () {
      final diff = InventoryDiff.between(
        _inventory([_gql('QUERY', 'me', 'query me { me { id } }')]),
        _inventory([_gql('QUERY', 'me', normalizeDocument('query me {\n  # who am I\n  me {\n    id\n  }\n}'))]),
      );
      expect(diff.isEmpty, isTrue);
    });

    test('a GraphQL argument change is reported without field paths', () {
      final diff = InventoryDiff.between(
        _inventory([_gql('QUERY', 'feed', 'query feed { posts(first: 10) { id } }')]),
        _inventory([_gql('QUERY', 'feed', 'query feed { posts(first: 20) { id } }')]),
      );
      expect(renderDiffText(diff), contains('QUERY feed: document changed'));
    });

    test('renders a markdown table with one row per change', () {
      final diff = InventoryDiff.between(
        _inventory([_op('GET', '/v1/orders', enclosing: 'Orders.list')]),
        _inventory([_op('GET', '/v2/orders', enclosing: 'Orders.list'), _op('POST', '/a|b', enclosing: 'X.y')]),
      );
      final markdown = renderDiffMarkdown(diff);
      expect(markdown, contains('1 added · 1 changed'));
      expect(markdown, contains(r'`POST /a\|b`'));
      expect(markdown, contains('~~`GET /v1/orders`~~ → `GET /v2/orders`'));
    });
  });

  group('scanAtRef', () {
    late Directory repo;

    setUpAll(() async {
      final fixture = p.join('test', 'fixtures', 'http_direct');
      if (!File(p.join(fixture, '.dart_tool', 'package_config.json')).existsSync()) {
        final result = await Process.run(Platform.resolvedExecutable, ['pub', 'get'], workingDirectory: fixture);
        if (result.exitCode != 0) fail('dart pub get failed in $fixture:\n${result.stderr}');
      }
      repo = await Directory.systemTemp.createTemp('api_atlas_diff_test_');
      await _copy(Directory(fixture), repo);
      await File(p.join(repo.path, '.gitignore')).writeAsString('.dart_tool/\npubspec.lock\n');
      await _git(repo, ['init', '--quiet']);
      await _git(repo, ['add', '.']);
      await _git(repo, ['-c', 'user.name=t', '-c', 'user.email=t@example.com', 'commit', '--quiet', '-m', 'base']);

      final api = File(p.join(repo.path, 'lib', 'api.dart'));
      final source = await api.readAsString();
      await api.writeAsString(
        source
            .replaceFirst("'https://api.example.com/users'", "'https://api.example.com/v2/users'")
            .replaceFirst("await _client.delete(Uri.https(_host, '/sessions/\$token'));", '')
            .replaceFirst(
              'void close()',
              "Future<void> ping() => _client.head(Uri.https(_host, '/ping'));\n\n  void close()",
            ),
      );
    });

    tearDownAll(() => repo.delete(recursive: true));

    test('compares the working tree with a committed ref', () async {
      final base = await scanAtRef(repo.path, 'HEAD');
      final head = await scan(await loadWorkspace(repo.path));
      final diff = InventoryDiff.between(base, head);

      expect(diff.changed.map((c) => '${c.$1.path} -> ${c.$2.path}'), ['/users -> /v2/users']);
      expect(diff.added.map((o) => o.key), ['HEAD /ping']);
      expect(diff.removed.map((o) => o.key), ['DELETE /sessions/{token}']);
    });

    test('cleans up its worktree', () async {
      await scanAtRef(repo.path, 'HEAD');
      final list = await _git(repo, ['worktree', 'list']);
      expect(list.trim().split('\n'), hasLength(1));
    });

    test('runs in a pre-commit hook', () async {
      final hooked = await Directory.systemTemp.createTemp('api_atlas_hook_test_');
      addTearDown(() => hooked.delete(recursive: true));
      await _copy(repo, hooked);
      await Directory(p.join(hooked.path, '.git')).delete(recursive: true);
      await _git(hooked, ['init', '--quiet']);
      await _git(hooked, ['add', '.']);
      await _git(hooked, ['-c', 'user.name=t', '-c', 'user.email=t@example.com', 'commit', '--quiet', '-m', 'base']);
      final api = File(p.join(hooked.path, 'lib', 'api.dart'));
      await api.writeAsString(
        (await api.readAsString()).replaceFirst(
          'void close()',
          "Future<void> health() => _client.get(Uri.https(_host, '/health'));\n\n  void close()",
        ),
      );
      await _git(hooked, ['add', '.']);
      final hook = File(p.join(hooked.path, '.git', 'hooks', 'pre-commit'));
      await hook.writeAsString(
        '#!/bin/sh\nexec "${Platform.resolvedExecutable}" "${p.absolute('bin', 'api_atlas.dart')}" '
        '--no-cache diff HEAD --fail-on-change\n',
      );
      await Process.run('chmod', ['+x', hook.path]);

      final result = await Process.run('git', [
        '-c',
        'user.name=t',
        '-c',
        'user.email=t@example.com',
        'commit',
        '-m',
        'health',
      ], workingDirectory: hooked.path);
      expect(result.exitCode, isNot(0));
      expect('${result.stdout}${result.stderr}', contains('GET https://api.example.com/health'));
      expect((await _git(hooked, ['worktree', 'list'])).trim().split('\n'), hasLength(1));
      expect(await _git(hooked, ['diff', '--cached', '--name-only']), 'lib/api.dart\n');
    }, testOn: '!windows');

    test('explains an unknown ref', () {
      expect(
        scanAtRef(repo.path, 'no-such-branch'),
        throwsA(isA<WorkspaceException>().having((e) => e.message, 'message', contains('no-such-branch'))),
      );
    });
  });
}

Future<String> _git(Directory dir, List<String> args) async {
  final result = await Process.run('git', args, workingDirectory: dir.path);
  if (result.exitCode != 0) fail('git ${args.join(' ')} failed: ${result.stderr}');
  return '${result.stdout}';
}

Future<void> _copy(Directory from, Directory to) async {
  await for (final entity in from.list(recursive: true)) {
    if (entity is! File) continue;
    final target = File(p.join(to.path, p.relative(entity.path, from: from.path)));
    await target.parent.create(recursive: true);
    await entity.copy(target.path);
  }
}
