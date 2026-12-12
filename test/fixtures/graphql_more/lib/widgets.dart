// graphql_flutter widgets and hooks.
import 'package:graphql_flutter/graphql_flutter.dart';

const _feed = 'query feed { posts { id title } }';

Object feed() => Query(
    options: QueryOptions(document: gql(_feed)), builder: (result) => result);

Object likeButton() => Mutation(
      options: MutationOptions(
          document: gql(r'mutation like($id: ID!) { like(id: $id) }')),
      builder: (run, result) => run,
    );

Object profile() =>
    useQuery(QueryOptions(document: gql('query profile { me { id } }')));
