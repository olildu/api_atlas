import 'package:chopper/chopper.dart';

import 'users_service.dart';

final chopper = ChopperClient(
  baseUrl: Uri.parse('https://api.example.com/v1'),
  services: [UsersService.create()],
);

class UsersRepository {
  UsersRepository(this._users);

  final UsersService _users;

  Future<void> load() async {
    await _users.list(1, 'a');
    await _users.byId('42');
    await _users.add({'name': 'a'});
  }

  Future<void> rename(String id) => _users.update(id, {'name': 'b'});

  Future<void> remove(String id) => chopper.getService<UsersService>().remove(id);
}
