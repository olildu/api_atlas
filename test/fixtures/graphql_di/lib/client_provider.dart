// Builds the client the locator hands out.
import 'package:graphql/client.dart';

import 'env.dart';

class ClientProvider {
  GraphQLClient build() => GraphQLClient(
        link: AuthLink(getToken: () => 'Bearer token').concat(HttpLink(Env.apiUrl)),
        cache: GraphQLCache(),
      );
}
