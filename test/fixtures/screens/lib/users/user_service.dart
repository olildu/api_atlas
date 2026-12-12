import '../api_client.dart';

class UserService {
  UserService(this._api);

  final ApiClient _api;

  Future<String> me() => _api.get('/v1/users/me');

  Future<String> avatar() => _api.get('/v1/users/me/avatar');
}
