import 'client.dart';

Future<void> syncAll(ProductApi api, List<String> ids) async {
  for (final id in ids) {
    await api.product(id);
  }
  await Future.wait(ids.map((id) => api.product(id)));
}
