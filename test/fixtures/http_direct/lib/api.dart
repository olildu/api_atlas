// Direct package:http calls: top-level functions and a Client field.
import 'dart:convert';

import 'package:http/http.dart' as http;

const _host = 'api.example.com';

class User {
  const User(this.id, this.name);

  factory User.fromJson(Map<String, dynamic> json) => User(json['id'] as String, json['name'] as String);

  final String id;
  final String name;
}

Future<List<User>> fetchUsers() async {
  final response = await http.get(Uri.parse('https://api.example.com/users'));
  final body = jsonDecode(response.body) as List<dynamic>;
  return [for (final json in body) User.fromJson(json as Map<String, dynamic>)];
}

Future<String> login(String email, String password) async {
  final response = await http.post(Uri.https(_host, '/login'), body: {'email': email, 'password': password});
  if (response.statusCode != 200) throw StateError('Login failed: ${response.statusCode}');
  return (jsonDecode(response.body) as Map<String, dynamic>)['token'] as String;
}

class SessionStore {
  SessionStore(this._client);

  final http.Client _client;

  Future<void> revoke(String token) async {
    await _client.delete(Uri.https(_host, '/sessions/$token'));
  }

  void close() => _client.close();
}
