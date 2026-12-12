// A top-level URI builder passed straight to the client or through a local.
import 'dart:convert';

import 'package:http/http.dart';

Uri apiUri(String path) => Uri.https('api.example.com', path);

class Product {
  const Product(this.id, this.title);

  factory Product.fromJson(Map<String, dynamic> json) => Product(json['id'] as int, json['title'] as String);

  final int id;
  final String title;
}

class CatalogApi {
  CatalogApi(this._client);

  final Client _client;

  Future<List<Product>> products() async {
    final response = await _client.get(apiUri('/products'));
    final list = jsonDecode(response.body) as List<dynamic>;
    return [for (final json in list) Product.fromJson(json as Map<String, dynamic>)];
  }

  Future<void> removeProduct(int id) async {
    final url = apiUri('/products/$id');
    final response = await _client.delete(url);
    if (response.statusCode != 204) {
      throw ClientException('Could not remove product $id', url);
    }
  }
}
