// A BaseRequest subclass sent through client.send, with the method chosen by the wrapper.
import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

class AbortableRequest extends http.BaseRequest {
  AbortableRequest(super.method, super.url, {this.abortTrigger});

  final Future<void>? abortTrigger;
}

class AbortableClient {
  AbortableClient(this._inner);

  final http.Client _inner;

  Future<http.Response> get(Uri url, {Future<void>? abortTrigger}) =>
      _send('GET', url, abortTrigger: abortTrigger);

  Future<http.Response> delete(Uri url) => _send('DELETE', url);

  Future<http.Response> _send(String method, Uri url, {Future<void>? abortTrigger}) async {
    final request = AbortableRequest(method, url, abortTrigger: abortTrigger);
    final streamed = await _inner.send(request);
    return http.Response.fromStream(streamed);
  }
}

class GameRepository {
  GameRepository(this._client);

  static const _host = 'lichess.org';

  final AbortableClient _client;

  Future<Map<String, dynamic>> exportGame(String gameId, {Future<void>? cancel}) async {
    final response = await _client.get(Uri.https(_host, '/game/export/$gameId'), abortTrigger: cancel);
    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  Future<void> deleteBookmark(String gameId) async {
    await _client.delete(Uri.https(_host, '/bookmark/$gameId'));
  }
}
