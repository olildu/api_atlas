import 'dart:convert';
import 'dart:io';

import 'package:api_atlas/api_atlas.dart';
import 'package:api_atlas/src/mcp/projects.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

final _fixturesDir = p.join('test', 'fixtures');

void main() {
  late Directory temp;
  late String cacheDir;

  setUpAll(() async {
    for (final dir in Directory(_fixturesDir).listSync().whereType<Directory>()) {
      await _pubGet(dir.path);
    }
  });

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('api_atlas_cache_test_');
    cacheDir = p.join(temp.path, 'cache');
  });

  tearDown(() => temp.delete(recursive: true));

  /// A copy of the fixture [name] that the test may edit.
  Future<String> copyOf(String name) async {
    final to = Directory(p.join(temp.path, name));
    await _copy(Directory(p.join(_fixturesDir, name)), to);
    return to.path;
  }

  group('saved scan', () {
    late String app;
    late File client;

    setUp(() async {
      app = await copyOf('http_wrapper_class');
      client = File(p.join(app, 'lib', 'api_client.dart'));
    });

    Future<_Run> run({ScanCache? cache}) => _scan(app, cache ?? ScanCache(cacheDir));

    test('is read back when nothing changed', () async {
      final first = await run();
      final second = await run();
      expect(first.fromCache, isFalse);
      expect(second.fromCache, isTrue);
      expect(_json(second.inventory), _json(first.inventory));
    });

    test('survives a touch that leaves the content alone', () async {
      await run();
      client.setLastModifiedSync(DateTime.now().add(const Duration(minutes: 1)));
      expect((await run()).fromCache, isTrue);
    });

    test('is dropped when a file is edited, even to the same size', () async {
      await run();
      final source = client.readAsStringSync();
      client.writeAsStringSync(source.replaceFirst('api.example.com', 'api.example.org'));
      client.setLastModifiedSync(DateTime.now().add(const Duration(minutes: 1)));
      final edited = await run();
      expect(edited.fromCache, isFalse);
      expect(edited.inventory.operations.map((o) => o.baseUrl).toSet(), {'https://api.example.org'});
    });

    test('is dropped when a file is added', () async {
      await run();
      File(p.join(app, 'lib', 'extra.dart')).writeAsStringSync('void extra() {}\n');
      expect((await run()).fromCache, isFalse);
    });

    test('is dropped when api_atlas.yaml changes', () async {
      await run();
      File(p.join(app, 'api_atlas.yaml')).writeAsStringSync('exclude_hosts: [api.example.com]\n');
      final changed = await run();
      expect(changed.fromCache, isFalse);
      expect(changed.inventory.operations, isEmpty);
    });

    test('is not read by another version of the tool, nor are its facts', () async {
      await run();
      final other = await run(cache: ScanCache(cacheDir, version: '99.0.0'));
      expect(other.fromCache, isFalse);
      expect(other.inventory.stats.filesCached, 0);
    });

    test('is not shared between caller depths', () async {
      await run();
      final deeper = await _scan(app, ScanCache(cacheDir), callerDepth: 2);
      expect(deeper.fromCache, isFalse);
      expect(deeper.inventory.calls, isNotNull);
    });

    test('is scanned again and rewritten when the entry is damaged', () async {
      await run();
      for (final entry in _entries(cacheDir)) {
        entry.writeAsStringSync('{"key": ');
      }
      final again = await run();
      expect(again.fromCache, isFalse);
      expect(again.inventory.operations, hasLength(3));
      expect((await run()).fromCache, isTrue);
    });

    test('is scanned again when an entry has the wrong shape', () async {
      await run();
      for (final entry in _entries(cacheDir)) {
        final json = jsonDecode(entry.readAsStringSync()) as Map<String, Object?>;
        entry.writeAsStringSync(jsonEncode({...json, 'inventory': 'nonsense'}));
      }
      expect((await run()).fromCache, isFalse);
    });

    test('is not used without a cache', () async {
      await run();
      final uncached = await _scan(app, null);
      expect(uncached.fromCache, isFalse);
    });
  });

  group('saved facts', () {
    /// Scans [fixture], applies [edit] to a copy of it, and scans again with
    /// the cache. The result must match a scan without one.
    Future<Inventory> afterEdit(
      String fixture,
      String file,
      String Function(String source) edit, {
      int callerDepth = 0,
      int? expectCached,
    }) async {
      final app = await copyOf(fixture);
      await _scan(app, ScanCache(cacheDir), callerDepth: callerDepth);
      final target = File(p.join(app, 'lib', file));
      final source = target.readAsStringSync();
      final edited = edit(source);
      expect(edited, isNot(source), reason: 'the edit should change $file');
      target.writeAsStringSync(edited);

      final cached = await _scan(app, ScanCache(cacheDir), callerDepth: callerDepth);
      final uncached = await _scan(app, null, callerDepth: callerDepth);
      expect(cached.fromCache, isFalse);
      expect(_json(cached.inventory), _json(uncached.inventory));
      if (expectCached != null) expect(cached.inventory.stats.filesCached, expectCached);
      return cached.inventory;
    }

    test('an edited body is the only file resolved again', () async {
      final inventory = await afterEdit(
        'http_wrapper_class',
        'order_repository.dart',
        (s) => s.replaceFirst("'/orders/\$id'", "'/v2/orders/\$id'"),
        expectCached: 1,
      );
      expect(inventory.operations.map((o) => o.path), contains('/v2/orders/{id}'));
    });

    test('a wrapper whose body changed is resolved again, its callers are not', () async {
      final inventory = await afterEdit(
        'http_wrapper_class',
        'api_client.dart',
        (s) => s.replaceFirst(r"_client.get(Uri.parse('$_base$path'))", r"_client.get(Uri.parse('$_base$path?v=1'))"),
        expectCached: 1,
      );
      expect(inventory.operations.firstWhere((o) => o.path == '/orders/{id}').query, ['v']);
    });

    test('a wrapper moved down a line is pointed at where it is now', () async {
      final inventory = await afterEdit(
        'http_wrapper_class',
        'api_client.dart',
        (s) => s.replaceFirst('  Future<Map<String, dynamic>> get(', '\n  Future<Map<String, dynamic>> get('),
      );
      expect(inventory.wrappers.map((w) => '${w.name} ${w.location}:${w.location.column}'), [
        'ApiClient.get lib/api_client.dart:14:32',
        'ApiClient.post lib/api_client.dart:19:32',
      ]);
    });

    test('a renamed wrapper method resolves its callers again', () async {
      final inventory = await afterEdit(
        'http_wrapper_class',
        'api_client.dart',
        (s) => s.replaceFirst('Future<Map<String, dynamic>> get(', 'Future<Map<String, dynamic>> fetch('),
        expectCached: 0,
      );
      expect(inventory.operations.map((o) => o.path), isNot(contains('/orders/{id}')));
    });

    test('a constant changed in another file resolves the files using it', () async {
      final inventory = await afterEdit(
        'const_paths',
        'endpoints.dart',
        (s) => s.replaceFirst("'/v2/profile'", "'/v3/profile'"),
      );
      expect(inventory.operations.map((o) => o.path), contains('/v3/profile'));
    });

    test('a class that stops being a Bloc changes the screens that name it', () async {
      await afterEdit(
        'screens',
        'orders/orders_bloc.dart',
        (s) => s.replaceFirst('extends Bloc<OrdersEvent, String> ', ''),
        callerDepth: 6,
      );
    });

    test('a path dependency outside the repository is watched too', () async {
      final shared = Directory(p.join(temp.path, 'shared'));
      File(p.join(shared.path, 'pubspec.yaml'))
        ..createSync(recursive: true)
        ..writeAsStringSync('name: shared\nenvironment:\n  sdk: ^3.6.0\n');
      final hostFile = File(p.join(shared.path, 'lib', 'shared.dart'))
        ..createSync(recursive: true)
        ..writeAsStringSync("const host = 'api.example.com';\n");
      final app = Directory(p.join(temp.path, 'app'));
      Directory(p.join(app.path, '.git')).createSync(recursive: true);
      File(p.join(app.path, 'pubspec.yaml')).writeAsStringSync(
        'name: app\nenvironment:\n  sdk: ^3.6.0\ndependencies:\n  http: ^1.2.0\n  shared:\n    path: ../shared\n',
      );
      File(p.join(app.path, 'lib', 'api.dart'))
        ..createSync(recursive: true)
        ..writeAsStringSync(
          "import 'package:http/http.dart';\nimport 'package:shared/shared.dart';\n\n"
          "Future<void> users(Client client) => client.get(Uri.https(host, '/users'));\n",
        );
      final result = await Process.run(Platform.resolvedExecutable, [
        'pub',
        'get',
        '--offline',
      ], workingDirectory: app.path);
      if (result.exitCode != 0) fail('dart pub get failed:\n${result.stdout}\n${result.stderr}');

      expect((await loadWorkspace(app.path)).packages.map((pkg) => pkg.name), ['app']);
      await _scan(app.path, ScanCache(cacheDir));
      hostFile.writeAsStringSync("const host = 'api.example.org';\n");
      final again = await _scan(app.path, ScanCache(cacheDir));
      expect(again.fromCache, isFalse);
      expect(again.inventory.operations.single.baseUrl, 'https://api.example.org');
    });

    test('a new file resolves everything with full keys', () async {
      final app = await copyOf('http_wrapper_class');
      await _scan(app, ScanCache(cacheDir));
      File(p.join(app, 'lib', 'extra.dart')).writeAsStringSync('void extra() {}\n');
      final again = await _scan(app, ScanCache(cacheDir));
      expect(again.fromCache, isFalse);
      expect(again.inventory.stats.filesCached, again.inventory.stats.filesResolved);
    });

    test('damaged facts are resolved again', () async {
      final app = await copyOf('http_wrapper_class');
      await _scan(app, ScanCache(cacheDir));
      for (final entry in Directory(cacheDir).listSync().whereType<File>()) {
        entry.writeAsStringSync(entry.path.endsWith('.gz') ? 'not gzip' : '[');
      }
      final again = await _scan(app, ScanCache(cacheDir));
      expect(again.fromCache, isFalse);
      expect(again.inventory.stats.filesCached, 0);
      expect(again.inventory.operations, hasLength(3));
    });
  });

  group('callers', () {
    Future<ProcessResult> cli(List<String> args, {Map<String, String> env = const {}}) => Process.run(
      Platform.resolvedExecutable,
      ['bin/api_atlas.dart', ...args],
      environment: {'API_ATLAS_CACHE': p.join(temp.path, 'home'), ...env},
    );
    List<String> saved() {
      final dir = Directory(p.join(temp.path, 'home', 'scans'));
      return dir.existsSync() ? [for (final f in dir.listSync()) p.basename(f.path)] : [];
    }

    test('the CLI saves scans, unless told not to', () async {
      final app = await copyOf('http_direct');
      expect((await cli(['--no-cache', 'list', app])).exitCode, 0);
      expect((await cli(['list', app], env: {'API_ATLAS_NO_CACHE': '1'})).exitCode, 0);
      expect(saved(), isEmpty);
      final result = await cli(['list', '--json', app]);
      expect(result.exitCode, 0);
      expect(saved(), contains(startsWith('scan-')));
      final again = await cli(['list', '--json', app]);
      expect(
        _json(Inventory.fromJson(jsonDecode(again.stdout as String) as Map<String, Object?>)),
        _json(Inventory.fromJson(jsonDecode(result.stdout as String) as Map<String, Object?>)),
      );
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('a base ref scan is read back without a checkout', () async {
      final repo = await copyOf('http_direct');
      File(p.join(repo, '.gitignore')).writeAsStringSync('.dart_tool/\npubspec.lock\n');
      await _git(repo, ['init', '--quiet']);
      await _git(repo, ['add', '.']);
      await _git(repo, ['-c', 'user.name=t', '-c', 'user.email=t@example.com', 'commit', '--quiet', '-m', 'base']);

      var progress = 0;
      final first = await scanAtRef(repo, 'HEAD', cache: ScanCache(cacheDir), onProgress: (_) => progress++);
      expect(progress, greaterThan(0));
      progress = 0;
      final second = await scanAtRef(repo, 'HEAD', cache: ScanCache(cacheDir), onProgress: (_) => progress++);
      expect(progress, 0);
      expect(second.root, first.root);
      expect(_json(second), _json(first));

      // A new commit is a new key.
      File(p.join(repo, 'lib', 'extra.dart')).writeAsStringSync('void extra() {}\n');
      await _git(repo, ['add', '.']);
      await _git(repo, ['-c', 'user.name=t', '-c', 'user.email=t@example.com', 'commit', '--quiet', '-m', 'more']);
      await scanAtRef(repo, 'HEAD', cache: ScanCache(cacheDir), onProgress: (_) => progress++);
      expect(progress, greaterThan(0));
    });

    test('a base ref scan of more packages is not read back from one of fewer', () async {
      final repo = await copyOf('http_direct');
      File(p.join(repo, '.gitignore')).writeAsStringSync('.dart_tool/\npubspec.lock\n');
      await _git(repo, ['init', '--quiet']);
      await _git(repo, ['add', '.']);
      await _git(repo, ['-c', 'user.name=t', '-c', 'user.email=t@example.com', 'commit', '--quiet', '-m', 'base']);

      var progress = 0;
      await scanAtRef(repo, 'HEAD', cache: ScanCache(cacheDir));
      await scanAtRef(
        repo,
        'HEAD',
        cache: ScanCache(cacheDir),
        includePackages: ['http'],
        onProgress: (_) => progress++,
      );
      expect(progress, greaterThan(0), reason: 'a different set of packages is a different key');
      progress = 0;
      await scanAtRef(
        repo,
        'HEAD',
        cache: ScanCache(cacheDir),
        includePackages: ['http'],
        onProgress: (_) => progress++,
      );
      expect(progress, 0, reason: 'the same set is read back');
    });

    test('the MCP server reads saved scans on a cold start', () async {
      final app = await copyOf('http_direct');
      final first = await ProjectCache(disk: ScanCache(cacheDir)).inventory(app);
      expect(first.stats.filesCached, 0);
      final restarted = await ProjectCache(disk: ScanCache(cacheDir)).inventory(app);
      expect(restarted.stats.filesCached, restarted.stats.filesResolved);
      expect(_json(restarted), _json(first));
    });
  });

  test('keeps the cache under its size limit, dropping the oldest entries', () async {
    final first = await copyOf('http_direct');
    final second = await copyOf('dio');
    await _scan(first, ScanCache(cacheDir));
    final size = _entries(cacheDir).single.lengthSync();
    final oldest = _entries(cacheDir).single.path;
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await _scan(second, ScanCache(cacheDir, maxBytes: size * 3 ~/ 2));
    expect(_entries(cacheDir).map((f) => f.path), isNot(contains(oldest)));
    expect(_entries(cacheDir), hasLength(1));
  });

  group('cached and uncached scans agree', () {
    for (final fixture in Directory(_fixturesDir).listSync().whereType<Directory>().map((d) => p.basename(d.path))) {
      test(fixture, () async {
        final dir = p.join(_fixturesDir, fixture);
        final depth = fixture == 'screens' || fixture == 'lint' ? 6 : 0;
        final uncached = await _scan(dir, null, callerDepth: depth);
        await _scan(dir, ScanCache(cacheDir), callerDepth: depth);
        final cached = await _scan(dir, ScanCache(cacheDir), callerDepth: depth);
        expect(cached.fromCache, isTrue);
        expect(_json(cached.inventory), _json(uncached.inventory));

        // Without the saved scan, every file's facts come from the cache.
        for (final entry in _entries(cacheDir)) {
          entry.deleteSync();
        }
        final fromFacts = await _scan(dir, ScanCache(cacheDir), callerDepth: depth);
        expect(fromFacts.inventory.stats.filesCached, fromFacts.inventory.stats.filesResolved);
        expect(_json(fromFacts.inventory), _json(uncached.inventory));
      });
    }
  });
}

class _Run {
  _Run(this.inventory, {required this.fromCache});

  final Inventory inventory;
  final bool fromCache;
}

/// A saved scan is read back without resolving anything, so it reports no
/// progress.
Future<_Run> _scan(String dir, ScanCache? cache, {int callerDepth = 0}) async {
  var progress = 0;
  final inventory = await scan(
    await loadWorkspace(dir),
    cache: cache,
    callerDepth: callerDepth,
    onProgress: (_) => progress++,
  );
  return _Run(inventory, fromCache: progress == 0);
}

/// Everything a scan found, without the time it took.
String _json(Inventory inventory) {
  final json = inventory.toJson();
  (json['stats'] as Map<String, Object?>).remove('elapsedMs');
  return const JsonEncoder.withIndent(' ').convert({...json, 'calls': inventory.calls?.toJson()});
}

/// Saved scans; saved facts are left out.
List<File> _entries(String cacheDir) {
  final dir = Directory(cacheDir);
  if (!dir.existsSync()) return [];
  return [
    for (final entity in dir.listSync())
      if (entity is File && p.basename(entity.path).startsWith('scan-')) entity,
  ];
}

Future<void> _git(String dir, List<String> args) async {
  final result = await Process.run('git', args, workingDirectory: dir);
  if (result.exitCode != 0) fail('git ${args.join(' ')} failed: ${result.stderr}');
}

Future<void> _pubGet(String dir) async {
  if (File(p.join(dir, '.dart_tool', 'package_config.json')).existsSync()) return;
  final result = await Process.run(Platform.resolvedExecutable, ['pub', 'get'], workingDirectory: dir);
  if (result.exitCode != 0) fail('dart pub get failed in $dir:\n${result.stdout}\n${result.stderr}');
}

Future<void> _copy(Directory from, Directory to) async {
  await for (final entity in from.list(recursive: true)) {
    if (entity is! File) continue;
    final target = File(p.join(to.path, p.relative(entity.path, from: from.path)));
    await target.parent.create(recursive: true);
    await entity.copy(target.path);
  }
}
