import 'user_api.dart';

class UserRepository {
  UserRepository(this._api);

  final UserApi _api;

  Future<List<User>> activeUsers() => _api.listUsers(true);

  Future<User> currentUser() => _api.me();

  Future<User> user(int id) => _api.getUser(id);

  Future<User> register(String name) => _api.createUser({'name': name});

  Future<void> signOut(int userId, String session) async {
    await _api.endSession(userId, session);
  }
}
