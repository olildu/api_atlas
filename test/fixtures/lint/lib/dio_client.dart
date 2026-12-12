import 'package:dio/dio.dart';

final _dio = Dio(BaseOptions(baseUrl: 'https://api.example.com'));

Future<void> login(String user, String password) =>
    _dio.get<void>('/v1/session', queryParameters: {'user': user, 'password': password});

Future<void> config() => _dio.get<void>('/v1/config');

Future<void> configAgain() => _dio.get<void>('/v1/config');

Future<void> configOnceMore() => _dio.get<void>('/v1/config');

Future<void> ignored(String token) =>
    _dio.get<void>('/v1/legacy', queryParameters: {'token': token}); // api_atlas: ignore
