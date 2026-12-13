import 'package:dio/dio.dart';
import 'package:get_it/get_it.dart';
import 'package:graphql/client.dart';

import 'client_provider.dart';
import 'env.dart';

final locator = GetIt.instance;

void setUpLocator() {
  locator.registerLazySingleton<GraphQLClient>(() => ClientProvider().build());
  locator.registerSingleton(Dio(BaseOptions(baseUrl: 'https://rest.example.com/v1')));
  locator.registerFactory(
    () => GraphQLClient(link: HttpLink(Env.reportsUrl), cache: GraphQLCache()),
    instanceName: 'reports',
  );
  // Two registrations of one name: the endpoint is left unknown.
  locator.registerFactory<GraphQLClient>(
    () => GraphQLClient(link: HttpLink('https://a.example.com/graphql'), cache: GraphQLCache()),
    instanceName: 'search',
  );
}

void setUpSearchForTests() {
  locator.registerFactory<GraphQLClient>(
    () => GraphQLClient(link: HttpLink('https://b.example.com/graphql'), cache: GraphQLCache()),
    instanceName: 'search',
  );
}
