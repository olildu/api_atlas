import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'orders_bloc.dart';

class OrdersScreen extends StatelessWidget {
  const OrdersScreen({super.key});

  @override
  Widget build(BuildContext context) => BlocBuilder<OrdersBloc, String>(
        builder: (context, state) => TextButton(
          onPressed: () => context.read<OrdersBloc>().add(LoadOrders()),
          child: Text(state),
        ),
      );
}
