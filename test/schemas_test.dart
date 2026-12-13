import 'dart:convert';
import 'dart:io';

import 'package:api_atlas/api_atlas.dart';
import 'package:api_atlas/src/cli/console.dart';
import 'package:api_atlas/src/cli/diff_command.dart';
import 'package:api_atlas/src/cli/runner.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'json_schema.dart';

/// Every `--json` output, from real scans of the fixtures, against the
/// schemas published in doc/schemas.
void main() {
  final schemas = JsonSchemas(p.join('doc', 'schemas'));
  String fixture(String name) => p.join('test', 'fixtures', name);

  setUpAll(() async {
    for (final name in ['dio', 'graphql_basic', 'graphql_more', 'chopper_basic', 'sdk_clients', 'screens', 'lint']) {
      final dir = fixture(name);
      if (File(p.join(dir, '.dart_tool', 'package_config.json')).existsSync()) continue;
      final result = await Process.run(Platform.resolvedExecutable, ['pub', 'get'], workingDirectory: dir);
      if (result.exitCode != 0) fail('dart pub get failed in $dir:\n${result.stderr}');
    }
  });

  /// Runs the command and returns what it printed, parsed.
  Future<Object?> run(List<String> args, {RefScanner? refScanner}) async {
    final out = StringBuffer();
    final err = StringBuffer();
    final code = await AtlasRunner(
      console: Console(out: out, err: err),
      refScanner: refScanner,
    ).run(args);
    expect(code, anyOf(0, 1), reason: '$args: $err');
    return jsonDecode(out.toString());
  }

  void expectValid(Object? json, String schema) => expect(schemas.validate(json, schema), isEmpty);

  test('list', () async {
    for (final name in ['dio', 'graphql_more', 'graphql_basic', 'chopper_basic', 'sdk_clients']) {
      expectValid(await run(['list', '--json', fixture(name)]), 'list.schema.json');
    }
    final wrapped = await run(['list', '--json', fixture('graphql_basic')]) as Map;
    expect(wrapped['wrappers'], isNotEmpty);
  });

  test('diff', () async {
    // The base is the same project with one call moved and one gone, so the
    // diff has every kind of change.
    Future<Inventory> base(String path, String ref) async {
      final now = await scanPath(path);
      final [first, _, ...rest] = now.operations;
      final moved = Operation.fromJson({...first.toJson(), 'path': '/v0${first.path}'});
      return Inventory(root: now.root, operations: [moved, ...rest], stats: now.stats);
    }

    final diff = await run(['diff', '--json', 'main', fixture('dio')], refScanner: base) as Map;
    expect([diff['added'], diff['changed']], everyElement(isNotEmpty));
    expectValid(diff, 'diff.schema.json');
  });

  test('check, with OpenAPI and GraphQL', () async {
    final check = await run([
      'check',
      '--json',
      '--openapi',
      p.join('test', 'check', 'openapi3.yaml'),
      '--graphql-schema',
      p.join('test', 'check', 'schema.graphql'),
      fixture('graphql_more'),
    ]);
    expect(check, containsPair('graphql', isA<Map<String, Object?>>()));
    expectValid(check, 'check.schema.json');
    expectValid(
      await run([
        'check',
        '--json',
        '--graphql-schema',
        p.join('test', 'check', 'schema.graphql'),
        fixture('graphql_basic'),
      ]),
      'check.schema.json',
    );
  });

  test('usage', () async {
    expectValid(await run(['usage', '--json', 'GET /users/{id}', fixture('dio')]), 'usage.schema.json');
    expectValid(await run(['usage', '--json', 'User.name', fixture('graphql_basic')]), 'usage.schema.json');
    expectValid(
      await run([
        'usage',
        '--json',
        '--unused',
        '--graphql-schema',
        p.join('test', 'check', 'schema.graphql'),
        fixture('graphql_basic'),
      ]),
      'usage.schema.json',
    );
  });

  test('screens', () async {
    final screens = await run(['screens', '--json', fixture('screens')]) as Map;
    expect(screens['screens'], isNotEmpty);
    expectValid(screens, 'screens.schema.json');
  });

  test('lint', () async {
    final lint = await run(['lint', '--json', fixture('lint')]) as Map;
    expect(lint['findings'], isNotEmpty);
    expectValid(lint, 'lint.schema.json');
  });

  test('privacy', () async {
    expectValid(await run(['privacy', '--json', fixture('sdk_clients')]), 'privacy.schema.json');
    expectValid(await run(['privacy', '--json', fixture('dio')]), 'privacy.schema.json');
  });

  test('the validator reports what is wrong', () {
    final errors = schemas.validate({
      'schema': 1,
      'root': '/app',
      'stats': {'files': 1, 'filesResolved': 1, 'rounds': 1, 'wrappers': 0, 'elapsedMs': 3},
      'operations': [
        {
          'method': 'GET',
          'path': '/a',
          'client': 'curl',
          'location': {'path': 'lib/a.dart', 'line': 0, 'column': 1},
          'extra': true,
        },
      ],
    }, 'list.schema.json');
    expect(errors, [
      r'$.operations[0]: missing confidence',
      r'$.operations[0].client: curl is not one of [http, dio, dart:io, chopper, graphql, supabase, firestore, functions]',
      r'$.operations[0].location.line: 0 is below 1',
      r'$.operations[0]: unexpected extra',
    ]);
  });
}
