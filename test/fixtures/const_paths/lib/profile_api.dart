// Paths taken from constants declared in another file and in the class itself.
import 'dart:convert';

import 'package:http/http.dart';

import 'endpoints.dart';

class ProfileApi {
  ProfileApi(this._client);

  static const _settingsPath = '/v2/profile/settings';

  final Client _client;

  Future<Map<String, dynamic>> profile() async {
    final response = await _client.get(Uri.https(apiHost, profilePath));
    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  Future<void> updateSettings(Map<String, Object?> settings) async {
    await _client.put(Uri.https(apiHost, _settingsPath), body: jsonEncode(settings));
  }

  Future<List<dynamic>> notifications() async {
    final response = await _client.get(Uri.https(apiHost, Endpoints.notifications));
    return jsonDecode(response.body) as List<dynamic>;
  }

  Future<void> registerDevice(String token) async {
    await _client.post(Uri.https(apiHost, Endpoints.devices), body: {'token': token});
  }

  Future<void> unregisterDevice(String deviceId) async {
    await _client.delete(Uri.https(apiHost, '${Endpoints.devices}/$deviceId'));
  }
}
