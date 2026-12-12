// Repository -> service -> api client -> http, with the path decided here.
import 'order_service.dart';

class Order {
  const Order(this.id, this.status);

  factory Order.fromJson(Map<String, dynamic> json) => Order(json['id'] as String, json['status'] as String);

  final String id;
  final String status;
}

class OrderRepository {
  OrderRepository(this._service);

  final OrderService _service;

  Future<Order> order(String id) async => Order.fromJson(await _service.fetch('/v1/orders/$id'));

  Future<Order> checkout(String cartId) async {
    final json = await _service.submit('/v1/carts/$cartId/checkout', {'payment': 'card'});
    return Order.fromJson(json);
  }

  Future<void> cancel(Order order) => _service.remove('/v1/orders/${order.id}');
}
