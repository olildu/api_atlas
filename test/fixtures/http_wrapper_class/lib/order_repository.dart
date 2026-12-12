import 'api_client.dart';

class Order {
  const Order(this.id, this.total);

  factory Order.fromJson(Map<String, dynamic> json) => Order(json['id'] as String, json['total'] as num);

  final String id;
  final num total;
}

class OrderRepository {
  OrderRepository(this._api);

  final ApiClient _api;

  Future<Order> fetchOrder(String id) async {
    final json = await _api.get('/orders/$id');
    return Order.fromJson(json);
  }

  Future<Order> placeOrder(List<String> itemIds) async {
    final json = await _api.post('/orders', {'items': itemIds});
    return Order.fromJson(json);
  }

  Future<void> addNote(Order order, String note) => _api.post('/orders/${order.id}/notes', {'note': note});
}
