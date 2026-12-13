// A global client assigned at startup and used elsewhere.
import 'package:graphql/client.dart';

late GraphQLClient sharedClient;

GraphQLClient? _cached;

GraphQLClient get cachedClient => _cached ??= GraphQLClient(
      link: HttpLink('https://cached.example.com/graphql'),
      cache: GraphQLCache(),
    );
