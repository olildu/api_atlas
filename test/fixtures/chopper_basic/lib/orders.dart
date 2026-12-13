import 'orders_service.dart';

Future<void> loadOrder(OrdersService service, String id) => service.order(id);
