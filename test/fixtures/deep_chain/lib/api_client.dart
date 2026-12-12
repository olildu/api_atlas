import 'dart:convert';

import 'package:http/http.dart';

class ApiClient {
  ApiClient(this._client, {required this.token});

  final Client _client;
  final String token;

  final _baseUri = Uri.parse('https://shop.example.com');

  Future<Map<String, dynamic>> send(String method, String path, {Object? body}) async {
    final request = Request(method, _baseUri.resolve(path))
      ..headers['authorization'] = 'Bearer $token';
    if (body != null) request.body = jsonEncode(body);
    final response = await Response.fromStream(await _client.send(request));
    if (response.statusCode >= 400) {
      throw ClientException('$method $path failed with ${response.statusCode}', request.url);
    }
    return response.body.isEmpty ? const {} : jsonDecode(response.body) as Map<String, dynamic>;
  }
}
