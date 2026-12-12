// URL-like strings that are never sent: routes, opened links, share text, assets, a cache.
import 'dart:io';

abstract final class Routes {
  static const home = '/';
  static const settings = '/settings/profile';

  static String user(String id) => '/users/$id';
}

class AppRouter {
  final history = <String>[];

  void go(String location) => history.add(location);

  void openUser(String id) => go(Routes.user(id));
}

Future<bool> launchUrl(Uri url) async {
  final opener = Platform.isMacOS ? 'open' : 'xdg-open';
  final result = await Process.run(opener, [url.toString()]);
  return result.exitCode == 0;
}

final privacyPolicy = Uri.parse('https://example.com/legal/privacy');

Future<void> openHelp(String topic) => launchUrl(Uri.https('example.com', '/help/$topic'));

String inviteMessage(String code) {
  final link = Uri.https('example.com', '/invite/$code');
  return 'Join me on Example: $link';
}

class ResponseCache {
  final _entries = <String, String>{};

  String? get(String path) => _entries[path];

  void put(String path, String body) => _entries[path] = body;

  void delete(String path) => _entries.remove(path);
}

Future<List<int>> loadLogo() => File('assets/images/logo.png').readAsBytes();

void warmUp(ResponseCache cache) {
  cache.put('/api/users/me', '{}');
  cache.get('/api/users/me');
  cache.delete('/api/orders/1');
}
