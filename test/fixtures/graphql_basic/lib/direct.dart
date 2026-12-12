// The client used directly, with a known endpoint.
import 'package:graphql/client.dart';

final client = GraphQLClient(link: HttpLink('https://api.example.com/graphql'), cache: GraphQLCache());

Future<void> ping() => client.query(QueryOptions(document: gql('{ ping }')));

Stream<QueryResult> messages() =>
    client.subscribe(SubscriptionOptions(document: gql('subscription onMessage { messageAdded { id } }')));

Future<void> fromServer(String document) => client.query(QueryOptions(document: gql(document)));

Future<void> loadAndRun(Future<String> Function() load) async {
  await client.query(QueryOptions(document: gql(await load())));
}
