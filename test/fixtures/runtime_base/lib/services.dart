// Base URLs read at runtime, joined with or without a slash in between.
import 'package:dio/dio.dart';
import 'package:http/http.dart' as http;

import 'env.dart';

class ReleaseService {
  ReleaseService(this._dio);

  final Dio _dio;

  Future<void> latest() async {
    final base = Env.apiUrl.endsWith('/') ? Env.apiUrl : '${Env.apiUrl}/';
    await _dio.get('${base}releases/latest?platform=ios');
  }

  Future<void> report() async {
    final baseUri =
        Uri.parse(Env.apiUrl.endsWith('/') ? Env.apiUrl : '${Env.apiUrl}/');
    await _dio.postUri(baseUri.resolve('v1/reports'));
  }
}

class DeviceService {
  DeviceService({required String baseUrl}) : _baseUrl = baseUrl;

  final String _baseUrl;

  Future<void> register() => http.post(Uri.parse('$_baseUrl/api/devices'));

  Future<void> unregister(String id) =>
      http.delete(Uri.parse('$_baseUrl/api/devices/$id'));
}

class BillingService {
  Future<void> customers(String email) => http.get(Uri.https(
      '${Env.billingSite}.billing.example.com',
      '/api/customers',
      {'email': email}));

  Future<void> subscribe(String id) => http.post(Uri.parse(
      'https://${Env.billingSite}.billing.example.com/api/customers/$id/subscribe'));
}

Future<String?> ipAddress() async =>
    (await http.get(Uri.parse('https://ip.example.com'))).body;

Future<List<int>> download(String imageUrl) async =>
    (await http.get(Uri.parse(imageUrl))).bodyBytes;

class TokenService {
  TokenService(this._base);

  final String _base;

  Future<void> register() => _send('$_base/api/tokens');

  Future<void> _send(String url) => http.post(Uri.parse(url));
}

class Session {
  Session(this._devices);

  final DeviceService _devices;

  Future<void> start() => _devices.register();
}

Future<void> nextPage(String next) => http.get(Uri.parse('$next?page=2'));
