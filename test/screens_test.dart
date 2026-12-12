import 'dart:io';

import 'package:api_atlas/api_atlas.dart';
import 'package:api_atlas/src/flow/facts.dart';
import 'package:api_atlas/src/screens/screens.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  final dir = p.join('test', 'fixtures', 'screens');
  late ScreensReport report;

  setUpAll(() async {
    if (!File(p.join(dir, '.dart_tool', 'package_config.json')).existsSync()) {
      final result = await Process.run(Platform.resolvedExecutable, ['pub', 'get'], workingDirectory: dir);
      if (result.exitCode != 0) fail('dart pub get failed in $dir:\n${result.stderr}');
    }
    report = findScreens(await scan(await loadWorkspace(dir), callerDepth: screenDepth));
  });

  List<String> callsOf(String screen) => [
    for (final call in report.screens.firstWhere((s) => s.name == screen).calls)
      '${call.operation.method} ${call.operation.path}',
  ];

  test('reports a State as its widget, through initState and a tear-off', () {
    final profile = report.screens.firstWhere((s) => s.name == 'ProfileScreen');
    expect(profile.kind, ClassKind.widget);
    expect(profile.file, 'lib/users/profile_screen.dart');
    expect(callsOf('ProfileScreen'), ['GET /v1/users/me', 'GET /v1/users/me/avatar']);
    final avatar = profile.calls.firstWhere((c) => c.operation.path.endsWith('avatar'));
    expect(avatar.through, ['build', 'UserService.avatar']);
  });

  test('links Bloc handlers to the widgets that name the Bloc, across an interface', () {
    expect(callsOf('OrdersScreen'), ['GET /v1/orders', 'DELETE /v1/orders/{id}']);
    final load = report.screens.firstWhere((s) => s.name == 'OrdersScreen').calls.first;
    expect(load.through, contains('HttpOrderRepository.all'));
    expect(report.screens.map((s) => s.name), isNot(contains('App')));
  });

  test('reports a Cubit no widget names as the entry point', () {
    final cubit = report.screens.firstWhere((s) => s.name == 'ProductsCubit');
    expect(cubit.kind, ClassKind.bloc);
    expect(callsOf('ProductsCubit'), ['GET /v1/products']);
    expect(report.screens.last, cubit);
  });

  test('keeps calls no screen leads to', () {
    expect([for (final op in report.unreached) op.path], ['/v1/health']);
  });

  test('renders groups in order and JSON with the path to each call', () {
    final text = renderScreens(report);
    expect(text, startsWith('screens  6 calls · 2 screens\n'));
    expect(text.indexOf('OrdersScreen'), lessThan(text.indexOf('ProfileScreen')));
    expect(text.indexOf('ProductsCubit  Bloc, no widget found'), lessThan(text.indexOf('No screen found  1')));
    final json = renderScreensJson(report);
    expect(json, contains('"through": [\n            "_refresh",\n            "UserService.me"'));
    expect(json, contains('"unreached"'));
  });
}
