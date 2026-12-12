// An extension method on Client that sends the request and decodes JSON.
import 'dart:convert';

import 'package:http/http.dart';

const apiHost = 'api.example.com';

extension JsonClient on Client {
  Future<T> readJson<T>(Uri url, {required T Function(Map<String, dynamic>) mapper, Map<String, String>? headers}) async {
    final response = await get(url.replace(scheme: 'https', host: apiHost), headers: headers);
    if (response.statusCode != 200) {
      throw ClientException('Unexpected status ${response.statusCode}', url);
    }
    return mapper(jsonDecode(response.body) as Map<String, dynamic>);
  }
}
