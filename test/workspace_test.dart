import 'dart:convert';
import 'dart:io';

import 'package:api_atlas/api_atlas.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late String tmp;

  setUp(() => tmp = Directory.systemTemp.createTempSync('api_atlas_workspace_').resolveSymbolicLinksSync());
  tearDown(() => Directory(tmp).deleteSync(recursive: true));

  String at(String relative) => p.join(tmp, relative);

  void write(String relative, String contents) => File(at(relative))
    ..createSync(recursive: true)
    ..writeAsStringSync(contents);

  void package(String relative, {String? name, String body = '', bool lib = true}) {
    write(p.join(relative, 'pubspec.yaml'), 'name: ${name ?? p.basename(relative)}\n$body');
    if (lib) Directory(at(p.join(relative, 'lib'))).createSync(recursive: true);
  }

  void resolve(String relative, [Map<String, String> rootUris = const {}]) {
    final packages = [
      for (final MapEntry(:key, :value) in rootUris.entries) {'name': key, 'rootUri': value, 'packageUri': 'lib/'},
    ];
    write(
      p.join(relative, '.dart_tool', 'package_config.json'),
      jsonEncode({'configVersion': 2, 'packages': packages}),
    );
  }

  List<String> names(Workspace workspace) => [for (final pkg in workspace.packages) pkg.name];

  Matcher throwsWorkspaceException(Object message) =>
      throwsA(isA<WorkspaceException>().having((e) => e.message, 'message', message));

  group('single package', () {
    setUp(() {
      package('app');
      resolve('app');
    });

    test('scans the package itself', () async {
      final workspace = await loadWorkspace(at('app'));

      expect(workspace.root, at('app'));
      expect(workspace.packages.single.root, at('app'));
      expect(workspace.analysisRoots, [at('app/lib')]);
      expect(workspace.config.includePackages, isEmpty);
    });

    test('walks up from a subfolder to the nearest pubspec', () async {
      Directory(at('app/lib/src/api')).createSync(recursive: true);

      final workspace = await loadWorkspace(at('app/lib/src/api'));

      expect(workspace.root, at('app'));
      expect(names(workspace), ['app']);
    });

    test('accepts relative and unnormalized paths', () async {
      final workspace = await loadWorkspace(p.relative(at('app/lib/../lib')));

      expect(workspace.root, at('app'));
    });
  });

  test('fails when no folder has a pubspec', () {
    Directory(at('empty')).createSync();

    expect(loadWorkspace(at('empty')), throwsWorkspaceException(contains('No pubspec.yaml found')));
  });

  test('fails when the project has not been resolved', () {
    package('app');

    expect(
      loadWorkspace(at('app')),
      throwsWorkspaceException(allOf(contains(at('app')), contains('dart pub get'), contains('flutter pub get'))),
    );
  });

  group('pub workspace', () {
    setUp(() {
      package('repo', body: 'workspace:\n  - packages/app\n  - packages/core\n  - packages/tools\n', lib: false);
      package('repo/packages/app', body: 'resolution: workspace\ndependencies:\n  core: ^1.0.0\n');
      package('repo/packages/core', body: 'resolution: workspace\n');
      package('repo/packages/tools', body: 'resolution: workspace\n');
    });

    test('a member resolves through the workspace root and pulls in sibling dependencies', () async {
      resolve('repo');

      final workspace = await loadWorkspace(at('repo/packages/app'));

      expect(workspace.root, at('repo/packages/app'));
      expect(names(workspace), ['app', 'core']);
    });

    test('the root scans every member', () async {
      resolve('repo');

      final workspace = await loadWorkspace(at('repo'));

      expect(workspace.root, at('repo'));
      expect(names(workspace), ['app', 'core', 'tools']);
    });

    test('a member asks for pub get in the workspace root', () {
      resolve('repo/packages/app');

      expect(loadWorkspace(at('repo/packages/app')), throwsWorkspaceException(contains('in ${at('repo')}.')));
    });

    test('a member without a workspace root above it fails', () {
      package('lonely', body: 'resolution: workspace\n');

      expect(loadWorkspace(at('lonely')), throwsWorkspaceException(contains('resolution: workspace')));
    });
  });

  group('melos', () {
    void members() {
      package('repo/packages/auth');
      package('repo/packages/features/profile');
      package('repo/packages/legacy_api');
      package('repo/packages/no_code', lib: false);
      package('repo/packages/.cache/hidden');
      package('repo/apps/mobile');
      package('repo/tools/scripts');
      resolve('repo');
    }

    test('expands melos.yaml globs and honours ignore', () async {
      package('repo', name: 'repo_root', lib: false);
      write('repo/melos.yaml', '''
name: repo
packages:
  - packages/**
  - apps/*
ignore:
  - packages/legacy_*
''');
      members();

      final workspace = await loadWorkspace(at('repo'));

      expect(names(workspace), ['auth', 'mobile', 'profile']);
    });

    test('reads melos settings from the pubspec', () async {
      package(
        'repo',
        name: 'repo_root',
        lib: false,
        body: '''
melos:
  packages:
    - apps/**
    - packages/*
  ignore:
    - packages/auth
''',
      );
      members();

      final workspace = await loadWorkspace(at('repo'));

      expect(names(workspace), ['legacy_api', 'mobile']);
    });
  });

  group('path dependencies', () {
    setUp(() {
      Directory(at('repo/.git')).createSync(recursive: true);
      package(
        'repo/app',
        body: '''
dependencies:
  http: ^1.0.0
  shared:
    path: ../shared
  outside:
    path: ../../outside
  assets_only:
    path: ../assets_only
dev_dependencies:
  test_support:
    path: ../test_support
''',
      );
      package('repo/shared', body: 'dependencies:\n  util:\n    path: ../packages/util/\n');
      package('repo/packages/util', body: 'dependencies:\n  shared:\n    path: ../../shared\n');
      package('repo/test_support');
      package('repo/assets_only', lib: false);
      package('outside');
      resolve('repo/app');
    });

    test('are followed transitively inside the repository only', () async {
      final workspace = await loadWorkspace(at('repo/app'));

      expect(names(workspace), ['app', 'shared', 'test_support', 'util']);
      expect(workspace.packages.map((pkg) => pkg.root), contains(at('repo/packages/util')));
    });

    test('from pubspec_overrides.yaml are followed too', () async {
      package('repo/overridden');
      write('repo/app/pubspec_overrides.yaml', 'dependency_overrides:\n  overridden:\n    path: ../overridden\n');

      final workspace = await loadWorkspace(at('repo/app'));

      expect(names(workspace), contains('overridden'));
    });
  });

  group('include_packages', () {
    setUp(() {
      package('app');
      package('cache/hosted/private_sdk-1.2.0', name: 'private_sdk');
      package('cache/git/analytics-abc123', name: 'analytics');
      write('app/api_atlas.yaml', 'include_packages:\n  - private_sdk\n  - analytics\n');
    });

    test('are located through the package config', () async {
      resolve('app', {
        'app': '../',
        'private_sdk': '../../cache/hosted/private_sdk-1.2.0/',
        'analytics': Uri.directory(at('cache/git/analytics-abc123')).toString(),
      });

      final workspace = await loadWorkspace(at('app'));

      expect(names(workspace), ['app', 'analytics', 'private_sdk']);
      expect(workspace.packages.last.root, at('cache/hosted/private_sdk-1.2.0'));
      expect(workspace.config.includePackages, ['private_sdk', 'analytics']);
    });

    test('borrow the app\'s package config, having none of their own', () async {
      resolve('app', {
        'app': '../',
        'private_sdk': '../../cache/hosted/private_sdk-1.2.0/',
        'analytics': Uri.directory(at('cache/git/analytics-abc123')).toString(),
      });

      final workspace = await loadWorkspace(at('app'));

      final config = p.join(at('app'), '.dart_tool', 'package_config.json');
      expect(
        {for (final pkg in workspace.packages) pkg.name: pkg.packagesFile},
        {'app': null, 'analytics': config, 'private_sdk': config},
      );
      expect(workspace.ownRoots, [p.join(at('app'), 'lib')]);
    });

    test('can come from the caller instead of the file', () async {
      File(at('app/api_atlas.yaml')).deleteSync();
      resolve('app', {
        'app': '../',
        'private_sdk': '../../cache/hosted/private_sdk-1.2.0/',
        'analytics': Uri.directory(at('cache/git/analytics-abc123')).toString(),
      });

      final workspace = await loadWorkspace(at('app'), includePackages: ['analytics']);

      expect(names(workspace), ['app', 'analytics']);
      expect(workspace.config.includePackages, ['analytics']);
    });

    test('from the caller add to those in the file, each once', () async {
      resolve('app', {
        'app': '../',
        'private_sdk': '../../cache/hosted/private_sdk-1.2.0/',
        'analytics': Uri.directory(at('cache/git/analytics-abc123')).toString(),
      });
      write('app/api_atlas.yaml', 'include_packages:\n  - private_sdk\nexclude_hosts:\n  - example.com\n');

      final workspace = await loadWorkspace(at('app'), includePackages: ['analytics', 'private_sdk']);

      expect(names(workspace), ['app', 'analytics', 'private_sdk']);
      expect(workspace.config.includePackages, ['private_sdk', 'analytics']);
      expect(workspace.config.excludeHosts, ['example.com'], reason: 'the rest of the file is kept');
    });

    test('must be dependencies of the project', () {
      resolve('app', {'app': '../', 'private_sdk': '../../cache/hosted/private_sdk-1.2.0/'});

      expect(loadWorkspace(at('app')), throwsWorkspaceException(contains('`analytics` is listed in include_packages')));
    });
  });

  group('api_atlas.yaml', () {
    setUp(() {
      package('app');
      resolve('app');
    });

    test('is read from the package the user pointed at', () async {
      write('app/api_atlas.yaml', '''
exclude_hosts:
  - www.google-analytics.com
exclude_paths:
  - lib/generated/**
''');

      final workspace = await loadWorkspace(at('app/lib'));

      expect(workspace.config.excludeHosts, ['www.google-analytics.com']);
      expect(workspace.config.excludePaths, ['lib/generated/**']);
    });

    test('rejects unknown keys', () {
      write('app/api_atlas.yaml', 'exclude_host:\n  - example.com\n');

      expect(loadWorkspace(at('app')), throwsWorkspaceException(contains('Unknown key `exclude_host`')));
    });

    test('rejects values that are not lists of strings', () {
      write('app/api_atlas.yaml', 'exclude_hosts: example.com\n');

      expect(loadWorkspace(at('app')), throwsWorkspaceException(contains('`exclude_hosts`')));
    });
  });

  group('AtlasConfig.parse', () {
    test('treats an empty file as the defaults', () {
      final config = AtlasConfig.parse('');

      expect(config.includePackages, isEmpty);
      expect(config.excludeHosts, isEmpty);
      expect(config.excludePaths, isEmpty);
      expect(config.firstPartyHosts, isEmpty);
    });

    test('reads first_party_hosts', () {
      final config = AtlasConfig.parse('first_party_hosts: [example.com, api.example.org]');

      expect(config.firstPartyHosts, ['example.com', 'api.example.org']);
    });

    test('rejects a URL in first_party_hosts', () {
      expect(
        () => AtlasConfig.parse('first_party_hosts: [https://api.example.com/v1]'),
        throwsWorkspaceException(contains('lists `https://api.example.com/v1`. Give host names')),
      );
      expect(() => AtlasConfig.parse('first_party_hosts: example.com'), throwsWorkspaceException(contains('list of')));
    });

    test('reports malformed YAML', () {
      expect(() => AtlasConfig.parse('exclude_hosts: [a'), throwsWorkspaceException(contains('Could not parse')));
    });
  });
}
