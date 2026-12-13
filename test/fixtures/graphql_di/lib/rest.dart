import 'package:dio/dio.dart';
import 'package:get_it/get_it.dart';

class ProductsApi {
  final Dio _dio = GetIt.I<Dio>();

  Future<void> products() => _dio.get('/products');

  Future<void> product(String id) => GetIt.instance.get<Dio>().get('/products/$id');
}
