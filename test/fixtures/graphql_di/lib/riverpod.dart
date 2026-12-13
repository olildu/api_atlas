// The client from a Riverpod provider.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:graphql/client.dart';

final clientProvider = Provider((ref) => GraphQLClient(
      link: HttpLink('https://riverpod.example.com/graphql'),
      cache: GraphQLCache(),
    ));

Future<void> loadCarts(Ref ref) =>
    ref.read(clientProvider).query(QueryOptions(document: gql('query carts { carts { id } }')));

Future<void> loadWishes(Ref ref) =>
    ref.watch(clientProvider).query(QueryOptions(document: gql('query wishes { wishes { id } }')));
