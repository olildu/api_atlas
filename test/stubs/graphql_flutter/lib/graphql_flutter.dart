export 'package:graphql/client.dart';

class Query {
  const Query({required this.options, required this.builder});

  final QueryOptions options;
  final Object Function(QueryResult result) builder;
}

class Mutation {
  const Mutation({required this.options, required this.builder});

  final MutationOptions options;
  final Object Function(Object runMutation, QueryResult? result) builder;
}

class Subscription {
  const Subscription({required this.options, required this.builder});

  final SubscriptionOptions options;
  final Object Function(QueryResult result) builder;
}

QueryResult useQuery(QueryOptions options) => throw UnimplementedError();

Object useMutation(MutationOptions options) => throw UnimplementedError();
