import 'dart:convert';
import 'dart:io';

import 'package:api_atlas/api_atlas.dart';
import 'package:api_atlas/src/check/graphql_contract.dart';
import 'package:api_atlas/src/check/graphql_report.dart';
import 'package:api_atlas/src/check/graphql_schema.dart';
import 'package:api_atlas/src/check/openapi.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

Operation _op(String type, String name, String document, {List<String> fields = const [], int line = 1}) => Operation(
  method: type,
  path: name,
  client: 'graphql',
  location: SourceLocation('lib/api.dart', line, 1),
  confidence: Confidence.resolved,
  fields: fields,
  document: document,
);

Inventory _inventory(List<Operation> operations) => Inventory(
  root: '/app',
  operations: operations,
  stats: const ScanStats(files: 1, filesResolved: 1, rounds: 1, wrappers: 0, elapsed: Duration.zero),
);

void main() {
  late GraphqlSchema schema;
  setUpAll(() async => schema = await GraphqlSchema.load(p.join('test', 'check', 'schema.graphql')));

  group('GraphqlSchema', () {
    test('reads types, unions and roots from SDL', () {
      expect(schema.roots, {'query': 'Query', 'mutation': 'Mutation'});
      expect(schema.fieldType('Query', 'users'), 'User');
      expect(schema.fieldType('User', '__typename'), 'String');
      expect(schema.possibleTypes['Viewer'], {'User', 'Guest'});
    });

    test('reads an introspection result', () {
      final file = File(p.join(Directory.systemTemp.createTempSync('atlas').path, 'schema.json'))
        ..writeAsStringSync(
          jsonEncode({
            'data': {
              '__schema': {
                'queryType': {'name': 'Root'},
                'mutationType': null,
                'types': [
                  {
                    'kind': 'OBJECT',
                    'name': 'Root',
                    'fields': [
                      {
                        'name': 'items',
                        'type': {
                          'kind': 'NON_NULL',
                          'name': null,
                          'ofType': {
                            'kind': 'LIST',
                            'name': null,
                            'ofType': {'kind': 'OBJECT', 'name': 'Item'},
                          },
                        },
                      },
                    ],
                  },
                  {
                    'kind': 'OBJECT',
                    'name': 'Item',
                    'fields': [
                      {
                        'name': 'id',
                        'type': {'kind': 'SCALAR', 'name': 'ID'},
                      },
                    ],
                  },
                ],
              },
            },
          }),
        );
      return GraphqlSchema.load(file.path).then((s) {
        expect(s.roots, {'query': 'Root'});
        expect(s.fieldType('Root', 'items'), 'Item');
      });
    });

    test('rejects a file that is not a schema', () {
      final file = File(p.join(Directory.systemTemp.createTempSync('atlas').path, 'x.graphql'))
        ..writeAsStringSync('query { me }');
      expect(GraphqlSchema.load(file.path), throwsA(isA<SpecException>()));
    });
  });

  group('checkGraphql', () {
    test('accepts operations whose every field is in the schema', () {
      final report = checkGraphql(
        _inventory([
          _op('QUERY', 'me', 'query me { me { __typename ... on User { id name } } }'),
          _op('MUTATION', 'renameUser', r'mutation renameUser($n: String!) { renameUser(name: $n) { id } }'),
        ]),
        schema,
      );
      expect(report.valid, hasLength(2));
      expect(report.hasProblems, isFalse);
    });

    test('reports fields the schema does not have, at any depth', () {
      final report = checkGraphql(
        _inventory([_op('QUERY', 'users', 'query users { users { id emial } total: userCount }')]),
        schema,
      );
      expect(
        [for (final f in report.unknownFields) '${f.path} ${f.type}.${f.field}'],
        ['users.emial User.emial', 'userCount Query.userCount'],
      );
      expect(report.hasProblems, isTrue);
    });

    test('follows fragments defined in the document', () {
      final report = checkGraphql(
        _inventory([_op('QUERY', 'users', 'query users { users { ...F } } fragment F on User { id nick }')]),
        schema,
      );
      expect(report.unknownFields.single.path, 'users.nick');
    });

    test('reports operation types the schema does not serve', () {
      final report = checkGraphql(
        _inventory([_op('SUBSCRIPTION', 'onMessage', 'subscription onMessage { messageAdded { id } }')]),
        schema,
      );
      expect(report.unservedOperations.single.path, 'onMessage');
    });

    test('checks only top-level fields of a document with runtime gaps', () {
      final report = checkGraphql(
        _inventory([
          _op('QUERY', 'byIds', 'query byIds { products(ids: ) { id } }', fields: ['products']),
        ]),
        schema,
      );
      expect(report.partlyChecked, hasLength(1));
      expect(report.hasProblems, isFalse);
    });

    test('lists root fields nothing selects', () {
      final report = checkGraphql(_inventory([_op('QUERY', 'ping', '{ ping }')]), schema);
      expect(report.unused, contains('Query.orders'));
      expect(report.unused, isNot(contains('Query.ping')));
    });

    test('renders text and markdown', () {
      final report = checkGraphql(
        _inventory([_op('QUERY', 'users', 'query users { users { id emial } }', line: 7)]),
        schema,
      );
      expect(renderGraphqlText(report), contains('users.emial: User has no emial'));
      expect(renderGraphqlText(report), contains('0 of 1 GraphQL operation matches the schema'));
      expect(renderGraphqlMarkdown(report), contains('`users.emial`'));
    });

    test('renders GitHub annotations', () {
      final report = checkGraphql(
        _inventory([
          _op('QUERY', 'users', 'query users { users { id emial } }', line: 7),
          _op('SUBSCRIPTION', 'onMessage', 'subscription onMessage { messageAdded { id } }', line: 9),
        ]),
        schema,
      );
      final lines = renderGraphqlGithub(report, prefix: 'app').trimRight().split('\n');
      expect(lines.take(2), [
        '::error file=app/lib/api.dart,line=7,col=1,title=api_atlas check::QUERY users selects users.emial: User has no emial.',
        '::error file=app/lib/api.dart,line=9,col=1,title=api_atlas check::SUBSCRIPTION onMessage: the schema has no subscription root.',
      ]);
      expect(lines.last, startsWith('::notice title=api_atlas check::In the schema, never selected ('));
      expect(lines, hasLength(3));
    });
  });
}
