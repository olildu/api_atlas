import 'dart:convert';
import 'dart:io';

import 'package:api_atlas/api_atlas.dart';
import 'package:api_atlas/src/cli/console.dart';
import 'package:api_atlas/src/cli/runner.dart';
import 'package:api_atlas/src/out/privacy.dart';
import 'package:api_atlas/src/out/style.dart';
import 'package:api_atlas/src/privacy/privacy.dart';
import 'package:api_atlas/src/privacy/vendors.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

Operation _op(String method, String path, String file, int line, {String? baseUrl, String client = 'http'}) =>
    Operation(
      method: method,
      path: path,
      baseUrl: baseUrl,
      client: client,
      location: SourceLocation(file, line, 1),
      confidence: Confidence.resolved,
    );

final _operations = [
  _op('GET', '/users/{id}', 'lib/api/users.dart', 12, baseUrl: 'https://api.example.com'),
  _op('POST', '/users', 'lib/api/users.dart', 20, baseUrl: 'https://api.example.com/v1'),
  _op('GET', '/files', 'lib/api/files.dart', 4, baseUrl: 'https://cdn.example.com'),
  _op('POST', '/v1/charges', 'lib/pay/stripe.dart', 9, baseUrl: 'https://api.stripe.com'),
  _op('GET', '/v1/invoices', 'lib/pay/billing.dart', 30, baseUrl: 'https://{site}.chargebee.com/api'),
  _op('GET', '/me', 'lib/social.dart', 7, baseUrl: 'https://graph.facebook.com'),
  _op('GET', '/status', 'lib/misc.dart', 3, baseUrl: 'https://status.example.org'),
  _op('GET', '/orders', 'lib/orders.dart', 5, baseUrl: '{baseUrl}'),
  _op('GET', '/health', 'lib/orders.dart', 9, baseUrl: 'https://{host}'),
  _op('DELETE', '/orders/{id}', 'lib/orders.dart', 15),
  _op('QUERY', 'me', 'lib/user.dart', 6, client: 'graphql'),
];

void main() {
  test('calls through a backend SDK go to its vendor', () {
    final hosts = {
      for (final h in classifyHosts([
        _op('SELECT', 'orders', 'lib/orders.dart', 3, client: 'supabase'),
        _op('GET', 'users/{id}', 'lib/users.dart', 4, client: 'firestore'),
        _op('CALL', 'sendInvite', 'lib/invite.dart', 5, client: 'functions'),
      ]))
        h.name: h,
    };
    expect(hosts['Supabase']!.vendor, 'Supabase');
    expect(hosts['Firestore']!.vendor, 'Google (Firebase)');
    expect(hosts['Cloud Functions']!.vendor, 'Google (Firebase)');
    expect(hosts.values.every((h) => !h.isFirstParty), isTrue);
  });

  group('classifyHosts', () {
    final hosts = {
      for (final h in classifyHosts(
        _operations,
        firstPartyHosts: ['example.com'],
        excludedHosts: ['www.google-analytics.com'],
      ))
        h.name: h,
    };

    test('takes first_party_hosts and their subdomains as first-party', () {
      expect(hosts['api.example.com']!.firstParty, 'in first_party_hosts');
      expect(hosts['api.example.com']!.calls, hasLength(2));
      expect(hosts['api.example.com']!.methods, ['GET', 'POST']);
      expect(hosts['cdn.example.com']!.isFirstParty, isTrue);
      expect(hosts['status.example.org']!.isFirstParty, isFalse);
    });

    test('takes calls without a host in the code as first-party', () {
      expect(hosts['{baseUrl}']!.firstParty, 'base URL set at runtime');
      expect(hosts['{host}']!.firstParty, 'base URL set at runtime');
      expect(hosts[runtimeBase]!.firstParty, 'no host in the code');
      expect(hosts[runtimeGraphql]!.firstParty, 'no endpoint in the code');
    });

    test('names the vendor of third-party hosts by the longest suffix', () {
      expect(hosts['api.stripe.com']!.vendor, 'Stripe');
      expect(hosts['{site}.chargebee.com']!.vendor, 'Chargebee');
      expect(hosts['graph.facebook.com']!.vendor, 'Meta (Graph API)');
      expect(vendorOf('www.facebook.com'), 'Meta');
      expect(vendorOf('notstripe.com'), isNull);
      expect(hosts['status.example.org']!.vendor, isNull);
    });

    test('lists excluded hosts without calls', () {
      final excluded = hosts['www.google-analytics.com']!;
      expect(excluded.excluded, isTrue);
      expect(excluded.calls, isEmpty);
      expect(excluded.vendor, 'Google');
    });

    test('lets first_party_hosts win over the vendor table', () {
      final host = classifyHosts([_operations[3]], firstPartyHosts: ['stripe.com']).single;
      expect(host.firstParty, 'in first_party_hosts');
      expect(host.vendor, isNull);
    });
  });

  group('findSdks', () {
    late String tmp;

    setUp(() => tmp = Directory.systemTemp.createTempSync('api_atlas_privacy_').resolveSymbolicLinksSync());
    tearDown(() => Directory(tmp).deleteSync(recursive: true));

    void write(String relative, String contents) => File(p.join(tmp, relative))
      ..createSync(recursive: true)
      ..writeAsStringSync(contents);

    void resolve(String relative, List<String> names) => write(
      p.join(relative, '.dart_tool', 'package_config.json'),
      jsonEncode({
        'configVersion': 2,
        'packages': [
          for (final name in names) {'name': name, 'rootUri': '../../cache/$name-1.0.0/', 'packageUri': 'lib/'},
        ],
      }),
    );

    test('lists direct dependencies first, then known packages resolved through others', () async {
      write('app/pubspec.yaml', '''
name: app
dependencies:
  http: ^1.0.0
  firebase_analytics: ^11.0.0
  sentry_flutter: ^8.0.0
  geolocator: ^13.0.0
dev_dependencies:
  mixpanel_flutter: ^2.0.0
''');
      Directory(p.join(tmp, 'app', 'lib')).createSync(recursive: true);
      resolve('app', [
        'app',
        'http',
        'firebase_analytics',
        'sentry_flutter',
        'sentry',
        'geolocator',
        'device_info_plus',
        'mixpanel_flutter',
      ]);

      final sdks = findSdks(await loadWorkspace(p.join(tmp, 'app')));

      expect(
        [for (final s in sdks) s.package],
        ['firebase_analytics', 'geolocator', 'sentry_flutter', 'device_info_plus'],
      );
      expect(sdks.first.declaredIn, ['app']);
      expect(sdks.first.sdk.vendor, 'Google (Firebase)');
      expect(sdks[1].sdk.vendor, isNull);
      expect(sdks.last.isDirect, isFalse);
    });

    test('reads the package config of a pub workspace root', () async {
      write('pubspec.yaml', 'name: root\nworkspace: [app]\n');
      write('app/pubspec.yaml', 'name: app\nresolution: workspace\ndependencies:\n  purchases_flutter: any\n');
      Directory(p.join(tmp, 'app', 'lib')).createSync(recursive: true);
      resolve('.', ['root', 'app', 'purchases_flutter', 'onesignal_flutter']);

      final sdks = findSdks(await loadWorkspace(p.join(tmp, 'app')));

      expect(
        [for (final s in sdks) (s.package, s.isDirect)],
        [('purchases_flutter', true), ('onesignal_flutter', false)],
      );
    });
  });

  group('render', () {
    final report = PrivacyReport(
      root: '/work/my_app',
      hosts: classifyHosts(_operations, firstPartyHosts: ['example.com'], excludedHosts: ['www.google-analytics.com']),
      sdks: [
        SdkUse('firebase_analytics', knownSdks['firebase_analytics']!, declaredIn: ['my_app']),
        SdkUse('device_info_plus', knownSdks['device_info_plus']!),
      ],
    );

    test('text splits hosts and lists where each is called from', () {
      final text = renderPrivacy(report);
      expect(text, startsWith('my_app  5 third-party and 6 first-party hosts, 2 SDKs known to collect data\n'));
      expect(text.indexOf('Third-party hosts  5'), lessThan(text.indexOf('First-party hosts  6')));
      expect(text, contains('api.stripe.com'));
      expect(text, contains('Stripe'));
      expect(text, contains('pay/stripe.dart:9'));
      expect(text, contains('api/users.dart:12, api/users.dart:20'));
      expect(text, contains('left out by exclude_hosts'));
      expect(text, contains('Pulled in by other packages:\n  device_info_plus'));
      expect(text, contains('on device'));
      expect(text, contains('not legal advice'));
    });

    test('text keeps every line within the width', () {
      final lines = renderPrivacy(report, style: const Style(width: 60)).split('\n');
      expect(lines.where((l) => l.length > 60), isEmpty);
    });

    test('markdown has a table per third-party host and the SDKs', () {
      final md = renderPrivacyMarkdown(report);
      expect(md, startsWith('# Privacy starting point: my_app\n'));
      expect(md, contains('not legal advice'));
      expect(md, contains('| `api.stripe.com` | Stripe | 1 | POST |'));
      expect(md, contains('### `api.stripe.com` (Stripe)'));
      expect(md, contains('| POST | `/v1/charges` | `lib/pay/stripe.dart:9` |'));
      expect(md, contains('| `www.google-analytics.com` | Google | left out by `exclude_hosts` |  |'));
      expect(md, contains('| `firebase_analytics` | Google (Firebase) | '));
      expect(md, contains('| `device_info_plus` | on device | '));
      expect(md, contains('| another package |'));
      expect(md, contains('| `api.example.com` | in first_party_hosts | 2 | GET POST |'));
      expect(md, contains('- [ ] '));
    });

    test('json splits hosts and marks direct dependencies', () {
      final json = report.toJson();
      expect(json['schema'], privacySchemaVersion);
      final third = json['thirdParty'] as List;
      expect(third.first, containsPair('host', isA<String>()));
      expect(
        third.firstWhere((h) => (h as Map)['host'] == 'api.stripe.com'),
        allOf(containsPair('vendor', 'Stripe'), containsPair('methods', ['POST'])),
      );
      final sdks = json['sdks'] as List;
      expect(sdks.first, containsPair('declaredIn', ['my_app']));
      expect(sdks.last, containsPair('direct', false));
      expect(jsonEncode(json), isA<String>());
    });
  });

  group('command', () {
    late String tmp;
    late StringBuffer out;
    late StringBuffer err;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('api_atlas_privacy_').resolveSymbolicLinksSync();
      out = StringBuffer();
      err = StringBuffer();
      File(p.join(tmp, 'pubspec.yaml')).writeAsStringSync('name: app\ndependencies:\n  sentry_flutter: any\n');
      File(p.join(tmp, 'api_atlas.yaml')).writeAsStringSync('first_party_hosts: [example.com]\n');
      Directory(p.join(tmp, 'lib')).createSync();
      File(p.join(tmp, '.dart_tool', 'package_config.json'))
        ..createSync(recursive: true)
        ..writeAsStringSync('{"configVersion": 2, "packages": []}');
    });
    tearDown(() => Directory(tmp).deleteSync(recursive: true));

    Future<int> run(List<String> args) => AtlasRunner(
      console: Console(out: out, err: err),
      scanner: (path) async => Inventory(
        root: path,
        operations: _operations,
        stats: const ScanStats(files: 1, filesResolved: 1, rounds: 1, wrappers: 0, elapsed: Duration.zero),
      ),
    ).run(args);

    test('reads first_party_hosts and the dependencies of the project', () async {
      expect(await run(['privacy', '--json', tmp]), 0);
      final json = jsonDecode(out.toString()) as Map<String, Object?>;
      expect([for (final h in json['firstParty'] as List) (h as Map)['host']], contains('api.example.com'));
      expect([for (final s in json['sdks'] as List) (s as Map)['package']], ['sentry_flutter']);
      expect(err.toString(), isEmpty);
    });

    test('rejects --json with --md', () async {
      expect(await run(['privacy', '--json', '--md', tmp]), 64);
      expect(err.toString(), contains('Use only one of --json and --md.'));
    });
  });
}
