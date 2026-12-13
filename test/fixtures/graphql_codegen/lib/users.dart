import 'package:graphql/client.dart';

import 'graphql/user.graphql.dart';

final client = GraphQLClient(link: HttpLink('https://api.example.com/graphql'), cache: GraphQLCache());

Future<void> loadUser(String id) =>
    client.query$GetUser(Options$Query$GetUser(variables: Variables$Query$GetUser(id: id)));

Future<void> rename() => client.mutate$RenameUser();

Object watch() => client.watchQuery$GetUser();

Future<void> plainOptions() => client.query(Options$Query$GetUser());

Future<void> plainDocument() => client.query(QueryOptions(document: documentNodeQueryGetUser));
