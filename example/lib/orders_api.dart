import 'package:dio/dio.dart';

class ApiClient {
  ApiClient() : _dio = Dio(BaseOptions(baseUrl: 'https://api.example.com'));

  final Dio _dio;

  Future<Map<String, dynamic>> get(String path) async => (await _dio.get<Map<String, dynamic>>(path)).data!;

  Future<void> post(String path, Object? body) => _dio.post<void>(path, data: body);
}

class OrdersRepository {
  OrdersRepository(this._api);

  final ApiClient _api;

  Future<Map<String, dynamic>> order(int id) => _api.get('/v2/orders/$id');

  Future<void> place(Map<String, Object?> order) => _api.post('/v1/orders', order);
}

Future<void> cancel(ApiClient api, int id) => api.post('/v2/orders/$id/cancel', null);
