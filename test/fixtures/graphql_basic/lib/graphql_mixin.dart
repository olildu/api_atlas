// A mixin that every remote service uses, with the client from a locator.
import 'package:graphql/client.dart';

GraphQLClient Function() locateClient = () => throw UnimplementedError();

mixin GraphQLMixin {
  GraphQLClient get _client => locateClient();

  Future<Map<String, dynamic>?> query(String document, {Map<String, dynamic> variables = const {}}) async {
    final options = QueryOptions(document: gql(document), variables: variables);
    final result = await _client.query(options);
    return result.data;
  }

  Future<Map<String, dynamic>?> mutation(String document, {Map<String, dynamic> variables = const {}}) async {
    final result = await _client.mutate(MutationOptions(document: gql(document), variables: variables));
    return result.data;
  }
}
