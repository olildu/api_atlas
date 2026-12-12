import '../api_client.dart';

abstract class OrderRepository {
  Future<String> all();

  Future<void> cancel(String id);
}

class HttpOrderRepository implements OrderRepository {
  HttpOrderRepository(this._api);

  final ApiClient _api;

  @override
  Future<String> all() => _api.get('/v1/orders');

  @override
  Future<void> cancel(String id) => _api.delete('/v1/orders/$id');
}
