import 'dart:convert';
import 'dart:io';

import 'package:api_atlas/api_atlas.dart';
import 'package:api_atlas/src/cli/console.dart';
import 'package:api_atlas/src/cli/runner.dart';
import 'package:api_atlas/src/flow/call_graph.dart';
import 'package:api_atlas/src/version.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late StringBuffer out;
  late StringBuffer err;

  setUp(() {
    out = StringBuffer();
    err = StringBuffer();
  });

  Future<int> run(List<String> args, {Scanner scanner = scanPath}) => AtlasRunner(
    console: Console(out: out, err: err),
    scanner: scanner,
  ).run(args);

  Future<Inventory> fake(String path) async => Inventory(
    root: path,
    operations: const [
      Operation(
        method: 'GET',
        path: '/ping',
        client: 'http',
        location: SourceLocation('lib/a.dart', 1, 1),
        confidence: Confidence.resolved,
      ),
    ],
    stats: const ScanStats(files: 1, filesResolved: 1, rounds: 1, wrappers: 0, elapsed: Duration.zero),
  );

  test('reports a folder without a pubspec', () async {
    final dir = await Directory.systemTemp.createTemp('api_atlas_cli');
    addTearDown(() => dir.delete(recursive: true));

    expect(await run(['list', dir.path]), 66);
    expect(err.toString(), contains('pubspec.yaml'));
    expect(err.toString(), isNot(contains('#0')));
    expect(out.toString(), isEmpty);
  });

  test('rejects --json with --md', () async {
    expect(await run(['list', '--json', '--md'], scanner: fake), 64);
    expect(err.toString(), contains('Use only one of --json, --md and --hosts.'));
    expect(out.toString(), isEmpty);
  });

  test('rejects more than one path', () async {
    expect(await run(['list', 'a', 'b'], scanner: fake), 64);
  });

  test('prints only JSON with --json', () async {
    expect(await run(['list', '--json', 'app'], scanner: fake), 0);
    final inventory = Inventory.fromJson(jsonDecode(out.toString()) as Map<String, Object?>);
    expect(inventory.root, 'app');
    expect(err.toString(), isEmpty);
  });

  test('--file keeps the calls reported in a file and the wrappers declared in it', () async {
    final root = p.absolute('test', 'fixtures', 'deep_chain');
    if (!File(p.join(root, '.dart_tool', 'package_config.json')).existsSync()) {
      final result = await Process.run(Platform.resolvedExecutable, ['pub', 'get'], workingDirectory: root);
      if (result.exitCode != 0) fail('dart pub get failed in $root:\n${result.stderr}');
    }
    expect(
      await run([
        'list',
        '--json',
        '--file',
        'lib/order_service.dart',
        '--file',
        p.join(root, 'lib', 'api_client.dart'),
        root,
      ]),
      0,
    );
    final json = jsonDecode(out.toString()) as Map<String, Object?>;
    expect(json['operations'], isEmpty);
    expect(
      [for (final w in json['wrappers'] as List) (w as Map)['name']],
      ['ApiClient.send', 'OrderService.fetch', 'OrderService.submit', 'OrderService.remove'],
    );

    out.clear();
    expect(await run(['list', '--file', './lib/order_repository.dart', root]), 0);
    final lines = out.toString().trim().split('\n');
    expect(lines, hasLength(5));
    expect(lines.take(3), everyElement(contains('lib/order_repository.dart:')));
  });

  test('defaults the path to the current folder', () async {
    expect(await run(['list'], scanner: fake), 0);
    expect(out.toString(), startsWith('GET  /ping  lib/a.dart:1\n'));
  });

  test('writes to --output', () async {
    final dir = await Directory.systemTemp.createTemp('api_atlas_cli');
    addTearDown(() => dir.delete(recursive: true));
    final file = '${dir.path}/calls.md';

    expect(await run(['list', '--md', '--output', file], scanner: fake), 0);
    expect(out.toString(), isEmpty);
    expect(File(file).readAsStringSync(), contains('| GET | `/ping` | `lib/a.dart:1` |  |'));
  });

  test('lint exits with 1 only for findings as severe as --fail-on', () async {
    Future<Inventory> devHost(String path, {required int callerDepth}) async => Inventory(
      root: path,
      operations: const [
        Operation(
          method: 'GET',
          path: '/ping',
          baseUrl: 'https://staging.example.com',
          client: 'http',
          location: SourceLocation('lib/a.dart', 1, 1),
          confidence: Confidence.resolved,
        ),
      ],
      stats: const ScanStats(files: 1, filesResolved: 1, rounds: 1, wrappers: 0, elapsed: Duration.zero),
      calls: CallGraph(relative: (file) => file),
    );
    Future<int> lint(List<String> args) => AtlasRunner(
      console: Console(out: out, err: err),
      callerScanner: devHost,
    ).run(['lint', ...args]);

    expect(await lint([]), 0);
    expect(out.toString(), contains('dev-host  a.dart:1'));
    expect(await lint(['--fail-on', 'warning']), 1);
    out.clear();
    expect(await lint(['--json']), 0);
    expect(jsonDecode(out.toString()), containsPair('findings', hasLength(1)));
    expect(await lint(['--fail-on', 'never']), 64);
  });

  test('prints the version', () async {
    expect(await run(['--version']), 0);
    expect(out.toString(), '$packageVersion\n');
  });

  test('reports internal errors with exit code 70', () async {
    Future<Inventory> broken(String path) => throw StateError('boom');

    expect(await run(['list'], scanner: broken), 70);
    expect(err.toString(), contains('boom'));
    expect(err.toString(), isNot(contains('#0')));

    err.clear();
    expect(await run(['--verbose', 'list'], scanner: broken), 70);
    expect(err.toString(), contains('#0'));
  });
}
