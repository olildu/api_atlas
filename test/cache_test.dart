import 'dart:convert';
import 'dart:io';

import 'package:api_atlas/api_atlas.dart';
import 'package:api_atlas/src/cache/scan_cache.dart';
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

    test('is not read by another version of the tool', () async {
      await run();
      expect((await run(cache: ScanCache(cacheDir, version: '99.0.0'))).fromCache, isFalse);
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

List<File> _entries(String cacheDir) {
  final dir = Directory(cacheDir);
  if (!dir.existsSync()) return [];
  return [
    for (final entity in dir.listSync())
      if (entity is File && entity.path.endsWith('.json')) entity,
  ];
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
