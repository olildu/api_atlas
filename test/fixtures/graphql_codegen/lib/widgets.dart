import 'graphql/user.graphql.dart';

Object hook() => useQuery$GetUser();

Object widget() => Query$GetUser$Widget(builder: (result) => 'user');
