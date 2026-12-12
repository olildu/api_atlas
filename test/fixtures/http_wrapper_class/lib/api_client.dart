// An ApiClient wrapper whose callers decide the path.
import 'dart:convert';

import 'package:http/http.dart';

class ApiClient {
  ApiClient(this._client);

  static const _base = 'https://api.example.com';

  final Client _client;

  Future<Map<String, dynamic>> get(String path) async {
    final response = await _client.get(Uri.parse('$_base$path'));
    return _decode(response);
  }

  Future<Map<String, dynamic>> post(String path, Object? body) async {
    final response = await _client.post(
      Uri.parse('$_base$path'),
      headers: {'content-type': 'application/json'},
      body: jsonEncode(body),
    );
    return _decode(response);
  }

  Map<String, dynamic> _decode(Response response) {
    if (response.statusCode >= 400) {
      throw ClientException('HTTP ${response.statusCode}', response.request?.url);
    }
    return jsonDecode(response.body) as Map<String, dynamic>;
  }
}
