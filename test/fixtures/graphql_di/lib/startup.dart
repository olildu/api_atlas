import 'package:graphql/client.dart';

import 'globals.dart';

void startUp() {
  sharedClient = GraphQLClient(link: HttpLink('https://shared.example.com/graphql'), cache: GraphQLCache());
}

Future<void> loadReviews() =>
    sharedClient.query(QueryOptions(document: gql('query reviews { reviews { id } }')));

Future<void> loadTags() => cachedClient.query(QueryOptions(document: gql('query tags { tags { id } }')));
