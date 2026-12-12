import 'package:http/http.dart' as http;

class ProductApi {
  final _client = http.Client();

  Future<String> health() async => (await _client.get(Uri.parse('http://staging.example.com/v1/health'))).body;

  Future<String> product(String id) async =>
      (await _client.get(Uri.parse('http://staging.example.com/v1/products/$id'))).body;

  Future<String> geocode(String apiKey, String address) async =>
      (await _client.get(Uri.https('maps.example.com', '/v1/geocode', {'key': apiKey, 'address': address}))).body;

  Future<String> search(String term) async =>
      (await _client.get(Uri.parse('https://api.example.com/v1/search?q=$term&page=1'))).body;

  Future<String> local() async => (await _client.get(Uri.parse('http://10.0.2.2:8080/v1/ping'))).body;
}
