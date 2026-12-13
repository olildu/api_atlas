import 'dart:io';

import 'package:api_atlas/api_atlas.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  final dir = p.join('test', 'fixtures', 'graphql_codegen');
  late List<Operation> operations;

  setUpAll(() async {
    if (!File(p.join(dir, '.dart_tool', 'package_config.json')).existsSync()) {
      final result = await Process.run(Platform.resolvedExecutable, ['pub', 'get'], workingDirectory: dir);
      if (result.exitCode != 0) fail('dart pub get failed in $dir:\n${result.stderr}');
    }
    operations = (await scan(await loadWorkspace(dir))).operations;
  });

  Operation at(String file, int line) =>
      operations.singleWhere((o) => o.location.path == file && o.location.line == line);

  test('document read from the generated constant', () {
    expect(
      at('lib/users.dart', 8).document,
      r'query GetUser($id: ID!) { user(id: $id) { ...UserFields __typename } } '
      'fragment UserFields on User { id name }',
    );
    expect(at('lib/users.dart', 8).fields, ['user']);
  });

  test('document read from the .graphql source when there is no constant', () {
    expect(
      at('lib/users.dart', 10).document,
      startsWith(r'mutation RenameUser($id: ID!, $name: String!) { renameUser(id: $id, name: $name) { id } }'),
    );
  });
}
