import 'package:http/http.dart' as http;

class ApiClient {
  ApiClient(this._client);

  final http.Client _client;

  Future<String> get(String path) async =>
      (await _client.get(Uri.parse('https://api.example.com$path'))).body;

  Future<void> delete(String path) =>
      _client.delete(Uri.parse('https://api.example.com$path'));
}
