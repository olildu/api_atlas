// URLs kept in constant collections and sent in a loop.
import 'package:http/http.dart';

final probeUris = List<Uri>.unmodifiable([
  Uri.parse('https://status.example.com/ping'),
  Uri.parse('https://cdn.example.com/favicon.ico'),
]);

const _reports = {
  '/reports/daily': 'daily',
  '/reports/weekly': 'weekly',
};

class HealthChecks {
  HealthChecks(this._client);

  final Client _client;

  Future<bool> anyReachable() async {
    final results = await Future.wait(probeUris.map((uri) => _client.head(uri)));
    return results.any((r) => r.statusCode < 400);
  }

  Future<void> warmReports() async {
    for (final report in _reports.entries) {
      await _client.get(Uri.https('api.example.com', report.key));
    }
  }

  Future<void> warmReportsAgain() async {
    for (final path in _reports.keys) {
      await _client.get(Uri.https('api.example.com', path));
    }
  }
}
