// Handlers are registered with on<Event>, so nothing calls them directly.
import 'package:flutter_bloc/flutter_bloc.dart';

import 'order_repository.dart';

sealed class OrdersEvent {}

class LoadOrders extends OrdersEvent {}

class CancelOrder extends OrdersEvent {
  CancelOrder(this.id);

  final String id;
}

class OrdersBloc extends Bloc<OrdersEvent, String> {
  OrdersBloc(this._orders) : super('') {
    on<LoadOrders>(_onLoad);
    on<CancelOrder>((event, emit) => _orders.cancel(event.id));
  }

  final OrderRepository _orders;

  Future<void> _onLoad(LoadOrders event, Emitter<String> emit) async => emit(await _orders.all());
}
