import 'package:api_atlas/src/inventory/inventory.dart';
import 'package:api_atlas/src/inventory/operation.dart';
import 'package:api_atlas/src/out/listing.dart';
import 'package:api_atlas/src/out/style.dart';
import 'package:test/test.dart';

Operation _op(
  String method,
  String path,
  String file,
  int line, {
  String? baseUrl,
  String client = 'http',
  List<String> via = const [],
  Confidence confidence = Confidence.resolved,
}) => Operation(
  method: method,
  path: path,
  baseUrl: baseUrl,
  client: client,
  location: SourceLocation(file, line, 1),
  via: via,
  confidence: confidence,
);

void main() {
  final inventory = Inventory(
    root: '/work/my_app',
    operations: [
      _op('GET', '/users/{id}', 'lib/api/users.dart', 12, baseUrl: 'https://api.example.com', via: ['ApiClient.get']),
      _op('GET', '/users/{id}', 'lib/profile/profile_screen.dart', 40, baseUrl: 'https://api.example.com'),
      _op('POST', '/users', 'lib/api/users.dart', 20, baseUrl: 'https://api.example.com'),
      _op('QUERY', 'me', 'package:shared/src/user/user_service.dart', 6, client: 'graphql'),
      _op('GET', '', 'lib/misc.dart', 3, confidence: Confidence.heuristic),
      _op('GET', '/health', 'lib/misc.dart', 9),
    ],
    stats: const ScanStats(files: 1948, filesResolved: 900, rounds: 3, wrappers: 4, elapsed: Duration(seconds: 2)),
  );

  test('lists every group and marks repeats and unresolved calls', () {
    final text = renderListing(inventory);
    expect(text, startsWith('my_app  6 calls to 3 backends\n'));
    expect(text.indexOf('https://api.example.com  3'), lessThan(text.indexOf('Base URL set at runtime  2')));
    expect(text.indexOf('Base URL set at runtime  2'), lessThan(text.indexOf('GraphQL  1')));
    expect(text, contains('api/users.dart:12 +1'));
    expect(text, contains('via ApiClient.get'));
    expect(text.indexOf('/health'), lessThan(text.indexOf('(URL known only at runtime) ?')));
    expect(text, contains('shared/src/user/user_service.dart:6'));
    expect(text, endsWith('? URL known only at runtime (1). --json shows the code.\n'));
  });

  test('keeps every line within the width', () {
    final lines = renderListing(inventory, style: const Style(width: 60)).split('\n');
    expect(lines.where((l) => l.length > 60), isEmpty);
  });

  test('shortens long locations to the first folder and the file', () {
    expect(
      shortLocation(const SourceLocation('lib/features/orders/data/remote/order_remote_service.dart', 93, 1), max: 40),
      'features/…/order_remote_service.dart:93',
    );
    expect(shortLocation(const SourceLocation('lib/api.dart', 5, 1)), 'api.dart:5');
  });

  test('groups calls through a backend SDK under its name', () {
    final sdk = Inventory(
      root: '/work/my_app',
      operations: [
        _op('GET', 'users/{id}', 'lib/users.dart', 4, client: 'firestore'),
        _op('SELECT', 'orders', 'lib/orders.dart', 8, client: 'supabase'),
        _op('CALL', 'sendInvite', 'lib/invite.dart', 2, client: 'functions'),
      ],
      stats: const ScanStats(files: 3, filesResolved: 3, rounds: 1, wrappers: 0, elapsed: Duration(seconds: 1)),
    );
    final text = renderListing(sdk, style: const Style(width: 100));
    expect(text, contains('\nFirestore  1\n  GET     users/{id}'));
    expect(text, contains('\nSupabase  1\n  SELECT  orders'));
    expect(text, contains('\nCloud Functions  1\n  CALL    sendInvite'));
  });
}
