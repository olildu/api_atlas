// ignore_for_file: unused_field

part of 'user_api.dart';

class _UserApi implements UserApi {
  _UserApi(this._dio, {this.baseUrl});

  final Dio _dio;

  String? baseUrl;

  @override
  Future<List<User>> listUsers(bool active) => throw UnimplementedError();

  @override
  Future<User> me() => throw UnimplementedError();

  @override
  Future<User> getUser(int id) => throw UnimplementedError();

  @override
  Future<User> createUser(Map<String, dynamic> body) => throw UnimplementedError();

  @override
  Future<void> endSession(int id, String session) => throw UnimplementedError();
}
