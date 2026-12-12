import 'api_client.dart';

class OrderService {
  OrderService(this._api);

  final ApiClient _api;

  Future<Map<String, dynamic>> fetch(String path) => _api.send('GET', path);

  Future<Map<String, dynamic>> submit(String path, Map<String, Object?> body) =>
      _api.send('POST', path, body: body);

  Future<void> remove(String path) => _api.send('DELETE', path);
}
