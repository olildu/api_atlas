// Dio verb methods, a *Uri method, request() with Options(method:), and a baseUrl.
import 'package:dio/dio.dart';

class UserApi {
  UserApi() : _dio = Dio(BaseOptions(baseUrl: 'https://api.example.com'));

  final Dio _dio;

  Future<Map<String, dynamic>> user(int id) async {
    final response = await _dio.get<Map<String, dynamic>>('/users/$id');
    return response.data!;
  }

  Future<void> placeOrder(Map<String, Object?> order) async {
    await _dio.post<Map>('/orders', data: order);
  }

  Future<bool> ping() async {
    final response = await _dio.getUri<void>(Uri.parse('/status'));
    return response.statusCode == 200;
  }

  Future<void> cancelOrder(int orderId) async {
    await _dio.request<void>('/orders/$orderId', options: Options(method: 'DELETE'));
  }
}
