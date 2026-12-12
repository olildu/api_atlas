import 'package:api_atlas/src/clients/graphql_document.dart';
import 'package:test/test.dart';

void main() {
  test('named operation with variables and nested selections', () {
    final op = readOperation(r'''
      mutation renameUser($name: String!) {
        renameUser(name: $name) { id owner { id } }
      }''')!;
    expect(op.type, 'mutation');
    expect(op.name, 'renameUser');
    expect(op.fields, ['renameUser']);
  });

  test('anonymous query shorthand', () {
    final op = readOperation('{ ping status }')!;
    expect(op.type, 'query');
    expect(op.name, isNull);
    expect(op.fields, ['ping', 'status']);
  });

  test('fragments before the operation are skipped', () {
    final op = readOperation('''
      fragment UserFields on User { id query }
      query users { users { ...UserFields } }''')!;
    expect(op.name, 'users');
    expect(op.fields, ['users']);
  });

  test('aliases, spreads, inline fragments and directives', () {
    final op = readOperation(r'''
      query feed($withAds: Boolean!) {
        list: posts(first: 10) { id }
        ...Common
        ... on Query { trending { id } }
        ads @include(if: $withAds) { id }
      }''')!;
    expect(op.fields, ['posts', 'ads']);
  });

  test('comments and strings are ignored', () {
    final op = readOperation('''
      # query notThis { x }
      query real { search(text: "mutation fake { y }") { id } }''')!;
    expect(op.name, 'real');
    expect(op.fields, ['search']);
  });

  test('a runtime value left blank does not break the header', () {
    final op = readOperation('query byIds { items(ids: ) {   } }')!;
    expect(op.name, 'byIds');
    expect(op.fields, ['items']);
  });

  test('a document of fragments only has no operation', () {
    expect(readOperation('fragment A on User { id }'), isNull);
  });
}
