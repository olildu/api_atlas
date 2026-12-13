import 'package:graphql/client.dart';

import 'graphql_mixin.dart';
import 'locator.dart';

class UsersService with GraphQLMixin {
  Future<void> me() => query('query me { me { id } }');

  Future<void> rename() => mutation('mutation renameUser { renameUser(name: "a") { id } }');

  Future<void> orders() => locator<GraphQLClient>().query(QueryOptions(document: gql('query orders { orders { id } }')));

  Future<void> report() => locator<GraphQLClient>(instanceName: 'reports')
      .query(QueryOptions(document: gql('query report { report { total } }')));

  Future<void> search() => locator<GraphQLClient>(instanceName: 'search')
      .query(QueryOptions(document: gql('query search { search { id } }')));
}
