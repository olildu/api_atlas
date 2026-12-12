// GraphQL posted as JSON over package:http and Dio.
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:http/http.dart' as http;

const _endpoint = 'https://api.example.com/graphql';

Future<void> stats() => http.post(Uri.parse(_endpoint),
    body: jsonEncode({'query': 'query stats { stats { count } }'}));

class GqlClient {
  GqlClient(this._dio);

  final Dio _dio;

  Future<Response<Object?>> run(String document,
          [Map<String, dynamic> variables = const {}]) =>
      _dio.post('/v2/graphql',
          data: {'query': document, 'variables': variables});
}

Future<void> orders(GqlClient client) =>
    client.run('query orders { orders { id } }');

// A search API that happens to take a `query`: still a REST call.
Future<void> search(Dio dio) => dio.post('/search', data: {'query': 'pizza'});
