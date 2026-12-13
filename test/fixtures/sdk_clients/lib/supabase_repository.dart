import 'package:supabase_flutter/supabase_flutter.dart';

final supabase = Supabase.instance.client;

class ProductsRepository {
  void all() => supabase.from('products').select();

  void one(int id) => supabase.from('products').select('id, name').eq('id', id).single();

  void add(Map<String, dynamic> product) => supabase.from('products').insert(product).select();

  void rename(int id, String name) => supabase.from('products').update({'name': name}).eq('id', id);

  void remove(int id) => supabase.from('products').delete().eq('id', id);

  void save(Map<String, dynamic> order) => supabase.from('orders').upsert(order);

  Stream<Object?> live() => supabase.from('orders').stream(primaryKey: ['id']);

  void total() => supabase.rpc('order_total', params: {'id': 1});

  Future<Object?> checkout() => supabase.functions.invoke('checkout', body: {'cart': 1});
}

// A table helper: each caller names the table.
class Tables {
  void fetch(String table) => Supabase.instance.client.from(table).select();
}

void loadStores(Tables tables) => tables.fetch('stores');
