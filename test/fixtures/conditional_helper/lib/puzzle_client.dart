// A wrapper that resolves relative URLs against its host with a conditional helper.
import 'package:http/http.dart';

class PuzzleClient {
  PuzzleClient(this._client);

  static const host = 'lichess.org';

  final Client _client;

  Uri _resolve(Uri url) => url.host.isNotEmpty ? url : Uri.https(host, url.path);

  Future<Response> get(Uri url) => _client.get(_resolve(url));

  Future<Response> post(Uri url, {Object? body}) => _client.post(_resolve(url), body: body);
}
