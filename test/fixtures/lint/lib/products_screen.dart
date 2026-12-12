import 'package:flutter/widgets.dart';

import 'client.dart';

class ProductsScreen extends StatelessWidget {
  const ProductsScreen(this.api, {super.key});

  final ProductApi api;

  @override
  Widget build(BuildContext context) => Column(children: [
        FutureBuilder(future: api.health(), builder: (context, snapshot) => const Text('')),
        TextButton(onPressed: () => api.product('1'), child: const Text('Load')),
        _footer(),
      ]);

  Widget _footer() => FutureBuilder(future: api.local(), builder: (context, snapshot) => const Text(''));
}
