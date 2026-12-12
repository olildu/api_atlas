// Provides the Bloc without sending it events, so it is not a screen for them.
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:http/http.dart' as http;

import 'api_client.dart';
import 'orders/order_repository.dart';
import 'orders/orders_bloc.dart';
import 'orders/orders_screen.dart';

class App extends StatelessWidget {
  const App({super.key});

  @override
  Widget build(BuildContext context) => BlocProvider<OrdersBloc>(
        create: (context) => OrdersBloc(HttpOrderRepository(ApiClient(http.Client()))),
        child: const OrdersScreen(),
      );
}
