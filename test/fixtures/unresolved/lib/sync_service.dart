// URLs that come from a config file read at runtime.
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart';

class AppSettings {
  const AppSettings({required this.baseUrl, required this.uploadUrl});

  factory AppSettings.fromJson(Map<String, dynamic> json) =>
      AppSettings(baseUrl: json['baseUrl'] as String, uploadUrl: json['uploadUrl'] as String);

  static Future<AppSettings> load(File file) async =>
      AppSettings.fromJson(jsonDecode(await file.readAsString()) as Map<String, dynamic>);

  final String baseUrl;
  final String uploadUrl;
}

class SyncService {
  SyncService(this._settings, this._client);

  final AppSettings _settings;
  final Client _client;

  Future<List<dynamic>> changesSince(int version) async {
    final response = await _client.get(Uri.parse(_settings.baseUrl + '/sync/changes?since=$version'));
    return jsonDecode(response.body) as List<dynamic>;
  }

  Future<void> upload(List<int> bytes) async {
    await _client.post(Uri.parse(_settings.uploadUrl), body: bytes);
  }
}
