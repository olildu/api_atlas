import 'package:http/http.dart';

import 'client_extension.dart';

class Account {
  const Account(this.username, this.email);

  factory Account.fromJson(Map<String, dynamic> json) =>
      Account(json['username'] as String, json['email'] as String);

  final String username;
  final String email;
}

class Preferences {
  const Preferences(this.theme);

  factory Preferences.fromJson(Map<String, dynamic> json) => Preferences(json['theme'] as String);

  final String theme;
}

class AccountRepository {
  AccountRepository(this._client);

  final Client _client;

  Future<Account> account() => _client.readJson(Uri(path: '/api/account'), mapper: Account.fromJson);

  Future<Preferences> preferences(String username) {
    return _client.readJson(Uri(path: '/api/account/$username/preferences'), mapper: Preferences.fromJson);
  }
}
