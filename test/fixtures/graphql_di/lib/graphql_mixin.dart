// Every service sends through this mixin, with the client from GetIt.
import 'package:get_it/get_it.dart';
import 'package:graphql/client.dart';

mixin GraphQLMixin {
  Future<Map<String, dynamic>?> query(String document) async {
    final options = QueryOptions(document: gql(document));
    final result = await GetIt.I.get<GraphQLClient>().query(options);
    return result.data;
  }

  Future<Map<String, dynamic>?> mutation(String document) async {
    final result = await GetIt.I<GraphQLClient>().mutate(MutationOptions(document: gql(document)));
    return result.data;
  }
}
