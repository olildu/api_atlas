import 'dart:convert';

import 'package:api_atlas/api_atlas.dart';
import 'package:api_atlas/src/check/graphql_contract.dart';
import 'package:api_atlas/src/check/graphql_schema.dart';
import 'package:api_atlas/src/cli/console.dart';
import 'package:api_atlas/src/cli/runner.dart';
import 'package:api_atlas/src/out/style.dart';
import 'package:api_atlas/src/usage/render.dart';
import 'package:api_atlas/src/usage/usage.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

Operation _call(
  String method,
  String path, {
  String? baseUrl = 'https://api.example.com',
  Confidence confidence = Confidence.resolved,
  String file = 'lib/api.dart',
  int line = 1,
  List<String> via = const [],
}) => Operation(
  method: method,
  path: path,
  baseUrl: baseUrl,
  client: 'dio',
  location: SourceLocation(file, line, 1),
  confidence: confidence,
  via: via,
);

Operation _graphql(String type, String name, String? document, {List<String> fields = const [], int line = 1}) =>
    Operation(
      method: type,
      path: name,
      client: 'graphql',
      location: SourceLocation('lib/graphql.dart', line, 1),
      confidence: Confidence.resolved,
      via: const ['GraphqlApi.query'],
      fields: fields,
      document: document,
    );

Inventory _inventory(List<Operation> operations) => Inventory(
  root: '/work/shop_app',
  operations: operations,
  stats: const ScanStats(files: 1, filesResolved: 1, rounds: 1, wrappers: 0, elapsed: Duration.zero),
);

UsageTarget _target(String text) => UsageTarget.parse(text)!;

List<String> _found(Usage usage) => [
  for (final use in usage.uses) '${use.operation.key}${use.fields.isEmpty ? '' : ' ${use.fields.join(',')}'}',
];

final _rest = [
  _call('GET', '/users/{id}', line: 10, via: ['ApiClient.get']),
  _call('DELETE', '/users/{userId}', line: 20),
  _call('GET', '/users/me', line: 30),
  _call('GET', '/orders', baseUrl: 'https://api.example.com/v2', line: 40),
  _call('GET', '/orders', baseUrl: 'https://legacy.example.com', line: 50),
  _call('GET', '', baseUrl: null, confidence: Confidence.heuristic, line: 60),
];

final _graphqlOps = [
  _graphql('QUERY', 'me', 'query me { me { ... on User { id name } } }', line: 1),
  _graphql('QUERY', 'users', 'query users { users { ...U } } fragment U on User { id name }', line: 2),
  _graphql('QUERY', 'products', 'query products { products(ids: []) { id } }', line: 3),
  _graphql('MUTATION', 'renameUser', r'mutation renameUser($n: String!) { renameUser(name: $n) { name } }', line: 4),
  _graphql('QUERY', 'byIds', 'query byIds { stores(ids: ) { id } }', fields: ['stores'], line: 5),
  _graphql('QUERY', 'dynamic', null, line: 6),
];

void main() {
  late GraphqlSchema schema;
  setUpAll(() async => schema = await GraphqlSchema.load(p.join('test', 'check', 'schema.graphql')));

  group('UsageTarget.parse', () {
    test('reads REST targets', () {
      expect(_target('/users/{id}'), isA<RestTarget>().having((t) => t.method, 'method', isNull));
      expect(_target('get /users/{id}'), isA<RestTarget>().having((t) => t.method, 'method', 'GET'));
      expect(
        _target('https://API.example.com/users'),
        isA<RestTarget>().having((t) => t.host, 'host', 'api.example.com').having((t) => t.path, 'path', '/users'),
      );
    });

    test('reads GraphQL fields and paths', () {
      expect(_target('User.email'), isA<FieldTarget>().having((t) => t.type, 'type', 'User'));
      expect(_target('me.email'), isA<FieldTarget>().having((t) => t.path, 'path', ['me', 'email']));
      expect(_target('email'), isA<FieldTarget>().having((t) => t.type, 'type', isNull));
      expect(_target('me.owner.email'), isA<FieldTarget>().having((t) => t.type, 'type', isNull));
    });

    test('rejects anything else', () {
      expect(UsageTarget.parse('GET users'), isNull);
      expect(UsageTarget.parse('user-email'), isNull);
      expect(UsageTarget.parse(''), isNull);
    });
  });

  group('walkSelections', () {
    test('places each field on the type it is selected on', () {
      final fields = <String>[];
      final walked = walkSelections(
        'query { me { __typename ... on User { id ...N } } } fragment N on User { name }',
        'Query',
        schema,
        (f) => fields.add('${f.path} ${f.type}.${f.field} -> ${f.returns}'),
      );
      expect(walked, isTrue);
      // `me` returns a union, so `__typename` on it is skipped.
      expect(fields, ['me Query.me -> Viewer', 'me.id User.id -> ID', 'me.name User.name -> String']);
    });

    test('reports unknown fields without walking below them', () {
      final fields = <String>[];
      walkSelections('{ users { nick { id } } }', 'Query', schema, (f) => fields.add('${f.path} ${f.returns}'));
      expect(fields, ['users User', 'users.nick null']);
    });

    test('returns false for a document that does not parse', () {
      expect(walkSelections('query { stores(ids: ) { id } }', 'Query', schema, (_) {}), isFalse);
    });
  });

  group('findUsage', () {
    test('matches REST paths whatever the placeholder names', () {
      final usage = findUsage(_inventory(_rest), _target('/users/{x}'));
      expect(_found(usage), ['GET /users/{id}', 'DELETE /users/{userId}', 'GET /users/me']);
      expect(usage.unread, hasLength(1));
    });

    test('filters by method and host, and accepts the base path', () {
      expect(_found(findUsage(_inventory(_rest), _target('DELETE /users/42'))), ['DELETE /users/{userId}']);
      expect(_found(findUsage(_inventory(_rest), _target('GET /v2/orders'))), ['GET /orders']);
      final legacy = findUsage(_inventory(_rest), _target('https://legacy.example.com/orders'));
      expect([for (final use in legacy.uses) use.operation.location.line], [50]);
    });

    test('matches a GraphQL path against the end of selected paths', () {
      final usage = findUsage(_inventory(_graphqlOps), _target('name'));
      expect(_found(usage), ['QUERY me me.name', 'QUERY users users.name', 'MUTATION renameUser renameUser.name']);
      expect(_found(findUsage(_inventory(_graphqlOps), _target('users.name'))), ['QUERY users users.name']);
      // `byIds` couldn't be parsed and `dynamic` has no document.
      expect(usage.unread.map((o) => o.path), ['byIds', 'dynamic']);
    });

    test('without a schema, matches Type.field by field name, and roots by operation type', () {
      expect(_found(findUsage(_inventory(_graphqlOps), _target('User.id'))), [
        'QUERY me me.id',
        'QUERY users users.id',
        'QUERY products products.id',
      ]);
      expect(_found(findUsage(_inventory(_graphqlOps), _target('Query.stores'))), ['QUERY byIds stores']);
      expect(_found(findUsage(_inventory(_graphqlOps), _target('Mutation.users'))), isEmpty);
    });

    test('with a schema, matches Type.field only on that type', () {
      final usage = findUsage(_inventory(_graphqlOps), _target('User.id'), schema: schema);
      expect(_found(usage), ['QUERY me me.id', 'QUERY users users.id']);
      expect(_found(findUsage(_inventory(_graphqlOps), _target('Product.id'), schema: schema)), [
        'QUERY products products.id',
      ]);
      expect(_found(findUsage(_inventory(_graphqlOps), _target('Query.stores'), schema: schema)), [
        'QUERY byIds stores',
      ]);
    });

    test('says when Type.field needs a schema', () {
      expect(needsSchema(_target('User.id')), isTrue);
      expect(needsSchema(_target('Query.me')), isFalse);
      expect(needsSchema(_target('me.id')), isFalse);
      expect(needsSchema(_target('/users')), isFalse);
    });
  });

  group('unusedFields', () {
    test('lists fields of every type that nothing selects', () {
      final unused = unusedFields([_inventory(_graphqlOps)], schema);
      expect(unused.byType['Query'], ['orders', 'ping']);
      expect(unused.byType['Mutation'], ['like', 'unlike']);
      expect(unused.byType['Guest'], ['token']);
      expect(unused.byType['Order'], ['id']);
      expect(unused.byType, isNot(contains('User')));
      // Only the top-level fields of `byIds` are known.
      expect(unused.byType['Store'], ['id']);
      expect(unused.unread.map((o) => o.path), ['byIds', 'dynamic']);
    });

    test('counts a field as used when any scan selects it', () {
      final old = _inventory([_graphql('QUERY', 'ping', '{ ping }')]);
      final unused = unusedFields([_inventory(const []), old], schema);
      expect(unused.byType['Query'], isNot(contains('ping')));
      expect(unused.byType['Query'], contains('orders'));
    });
  });

  group('rendering', () {
    test('groups uses by operation, with each place and its wrappers', () {
      final ops = [
        _call('GET', '/users/{id}', file: 'lib/api/users.dart', line: 12, via: ['UsersApi.get', 'ApiClient.get']),
        _call('GET', '/users/{id}', file: 'lib/profile/profile_screen.dart', line: 40),
        _call('GET', '/users/me', file: 'lib/api/users.dart', line: 30),
      ];
      final usage = findUsage(_inventory(ops), _target('GET /users/{id}'));
      expect(renderUsageText(_target('GET /users/{id}'), [(ref: null, usage: usage)]), '''
GET /users/{id}  2 operations from 3 places

  GET  https://api.example.com/users/{id}
      lib/api/users.dart:12               via UsersApi.get → ApiClient.get
      lib/profile/profile_screen.dart:40
  GET  https://api.example.com/users/me
      lib/api/users.dart:30
''');
    });

    test('shows the matched fields and notes a match by name', () {
      final usage = findUsage(_inventory(_graphqlOps.take(2).toList()), _target('User.name'));
      expect(renderUsageText(_target('User.name'), [(ref: null, usage: usage)], byName: true), '''
User.name  2 operations from 2 places

  QUERY  me     me.name
      lib/graphql.dart:1  via GraphqlApi.query
  QUERY  users  users.name
      lib/graphql.dart:2  via GraphqlApi.query

Matched any field named name. Give --graphql-schema to match on User only.
''');
    });

    test('keeps every line within a terminal width', () {
      final ops = [
        _call(
          'GET',
          '/users/{id}/orders/{orderId}/items/{itemId}/history',
          file: 'lib/features/orders/data/remote/order_items_remote_service.dart',
          via: ['OrderItemsRemoteService.history', 'ApiClient.get', 'HttpClient.send'],
        ),
      ];
      final target = _target('/users/{a}/orders/{b}/items/{c}/history');
      final text = renderUsageText(target, [
        (ref: null, usage: findUsage(_inventory(ops), target)),
      ], style: const Style(width: 60));
      expect(text.split('\n').where((l) => l.length > 60), isEmpty);
    });

    test('lists unused fields by type', () {
      final unused = unusedFields([_inventory(_graphqlOps.take(4).toList())], schema);
      expect(renderUnusedText(unused, refs: ['v1.0']), '''
9 fields on 6 types never selected by the working tree or v1.0

Guest
  token
Mutation
  like   unlike
Node
  id
Order
  id
Query
  orders   ping   stores
Store
  id
''');
    });
  });

  group('usage command', () {
    late StringBuffer out;
    late StringBuffer err;
    late List<String> scannedRefs;

    setUp(() {
      out = StringBuffer();
      err = StringBuffer();
      scannedRefs = [];
    });

    Future<int> run(List<String> args, List<Operation> operations, {Map<String, List<Operation>> refs = const {}}) =>
        AtlasRunner(
          console: Console(out: out, err: err),
          scanner: (path) async => _inventory(operations),
          refScanner: (path, ref) async {
            scannedRefs.add(ref);
            return _inventory(refs[ref] ?? const []);
          },
        ).run(args);

    test('exits 0 when the target is used and 1 when it is not', () async {
      expect(await run(['usage', '/users/{id}'], _rest), 0);
      expect(out.toString(), startsWith('/users/{id}  3 operations from 3 places\n'));

      out.clear();
      expect(await run(['usage', 'POST /users/{id}', 'app'], _rest), 1);
      expect(out.toString(), startsWith('POST /users/{id}  not used\n'));
    });

    test('scans each ref and exits 0 when any of them uses the target', () async {
      final old = [_graphql('QUERY', 'ping', '{ ping }', line: 9)];
      final args = ['usage', 'Query.ping', '--refs', 'v1.0,v1.1', '--graphql-schema', 'test/check/schema.graphql'];
      expect(await run(args, const [], refs: {'v1.0': old}), 0);
      expect(scannedRefs, ['v1.0', 'v1.1']);
      expect(out.toString(), '''
Query.ping  used in 1 of 3 versions

Working tree  not used

v1.0  1 operation from 1 place
  QUERY  ping  ping
      lib/graphql.dart:9  via GraphqlApi.query

v1.1  not used
''');
    });

    test('prints JSON', () async {
      expect(
        await run(['usage', 'User.name', '--json', '--graphql-schema', 'test/check/schema.graphql'], _graphqlOps),
        0,
      );
      final json = jsonDecode(out.toString()) as Map<String, Object?>;
      expect(json['schema'], usageSchemaVersion);
      expect(json['kind'], 'graphql');
      expect(json['used'], isTrue);
      final scan = (json['scans'] as List).single as Map<String, Object?>;
      expect(scan['ref'], isNull);
      expect(
        [for (final use in scan['uses'] as List) (use as Map)['matched']],
        [
          ['me.name'],
          ['users.name'],
          ['renameUser.name'],
        ],
      );
      expect((scan['uses'] as List).first, isNot(contains('document')));
      expect(scan['unread'], hasLength(2));
    });

    test('lists unused schema fields', () async {
      expect(await run(['usage', '--unused', '--graphql-schema', 'test/check/schema.graphql'], _graphqlOps), 0);
      expect(out.toString(), contains('Guest\n  token\n'));
      expect(
        out.toString(),
        endsWith('? 2 GraphQL operations not read in full; fields they select may be listed here.\n'),
      );

      out.clear();
      final args = ['usage', '--unused', '--json', '--graphql-schema', 'test/check/schema.graphql'];
      expect(await run(args, _graphqlOps), 0);
      final json = jsonDecode(out.toString()) as Map<String, Object?>;
      expect(json['unused'], containsPair('Query', ['orders', 'ping']));
    });

    test('rejects bad arguments with 64', () async {
      expect(await run(['usage'], const []), 64);
      expect(err.toString(), contains('Give what to look for'));
      expect(await run(['usage', 'a', 'b', 'c'], const []), 64);
      expect(await run(['usage', 'user-email'], const []), 64);
      expect(await run(['usage', '--unused'], const []), 64);
      expect(err.toString(), contains('--unused needs the schema'));
      expect(await run(['usage', '--unused', '--graphql-schema', 'test/check/schema.graphql', 'a', 'b'], const []), 64);
    });

    test('rejects a type or field the schema does not have', () async {
      final schemaArgs = ['--graphql-schema', 'test/check/schema.graphql'];
      expect(await run(['usage', 'Customer.id', ...schemaArgs], const []), 64);
      expect(err.toString(), contains('has no object or interface type Customer'));
      expect(await run(['usage', 'User.emial', ...schemaArgs], const []), 64);
      expect(err.toString(), contains('User has no field emial'));
    });

    test('exits 66 when the schema cannot be read', () async {
      expect(await run(['usage', 'User.id', '--graphql-schema', 'test/check/missing.graphql'], const []), 66);
      expect(err.toString(), contains('No schema at test/check/missing.graphql'));
      expect(out.toString(), isEmpty);
    });
  });
}
