import 'graphql_mixin.dart';

enum Catalog { products, stores }

class UserService with GraphQLMixin {
  Future<void> me() => query(_me);

  Future<void> rename(String name) => mutation(_rename, variables: {'name': name});

  Future<void> users() => query(_users);

  Future<void> catalog(Catalog kind, List<String> ids) => query(catalogByIds(kind), variables: {'ids': ids});
}

const _me = '''
query me {
  me {
    __typename
    ... on User {
      id
      name
    }
  }
}
''';

const _rename = r'''
mutation renameUser($name: String!) {
  renameUser(name: $name) { id }
}
''';

const _userFields = '''
fragment UserFields on User {
  id
  name
}
''';

const _users = '''
$_userFields
query users {
  list: users(first: 20) {
    ...UserFields
  }
  total: userCount
}
''';

String catalogByIds(Catalog kind) => switch (kind) {
  Catalog.products => 'query productsByIds(\$ids: [ID!]!) { products(ids: \$ids) { id } }',
  Catalog.stores => 'query storesByIds(\$ids: [ID!]!) { stores(ids: \$ids) { id } }',
};
