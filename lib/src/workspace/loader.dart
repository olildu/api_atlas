import 'dart:io';

import 'package:path/path.dart' as p;

import 'config.dart';
import 'package_config.dart';
import 'package_globs.dart';
import 'pubspec.dart';
import 'workspace.dart';

/// Finds the packages to scan for the project at [path].
///
/// [path] may be a package folder or any folder below one. The scan covers
/// that package, every member when it is a pub workspace or melos root, local
/// path dependencies inside the same repository, and the packages named in
/// `include_packages` in its `api_atlas.yaml`.
///
/// [includePackages] adds to `include_packages` from the file, for a caller
/// that decides what to scan without writing an `api_atlas.yaml`: a tool that
/// wraps api_atlas, say, scanning an app with a shared package it takes from
/// git.
///
/// The project must already be resolved: this reads
/// `.dart_tool/package_config.json` and never runs `pub get`.
Future<Workspace> loadWorkspace(String path, {List<String> includePackages = const []}) async {
  final start = Pubspec.read(_findPackageRoot(p.normalize(p.absolute(path))));
  final resolutionRoot = _resolutionRoot(start);
  final packageConfig = PackageConfig.read(resolutionRoot.dir);
  final config = _withIncluded(_readConfig(start.dir), includePackages);
  final boundary = _repoBoundary(start.dir);
  final members = _members(start).toList();
  final siblings = _workspaceMembersByName(resolutionRoot, resolutionRoot == start ? members : null);

  final pending = [
    start.dir,
    ...members,
    for (final name in config.includePackages) _locateIncluded(name, packageConfig),
  ];
  final found = <String, Pubspec>{};
  while (pending.isNotEmpty) {
    final dir = pending.removeLast();
    if (found.containsKey(dir)) continue;
    final pubspec = Pubspec.tryRead(dir);
    if (pubspec == null) continue;
    found[dir] = pubspec;
    pending.addAll(_localDependencies(pubspec, siblings).where((dep) => _isWithin(boundary, dep)));
  }

  final others = [
    for (final pubspec in found.values)
      if (pubspec.dir != start.dir)
        Package(pubspec.name, pubspec.dir, packagesFile: _hasOwnConfig(pubspec.dir) ? null : packageConfig.path),
  ]..sort((a, b) => a.name.compareTo(b.name));
  final packages = [
    Package(start.name, start.dir),
    ...others,
  ].where((pkg) => Directory(pkg.libDir).existsSync()).toList();

  return Workspace(root: start.dir, packages: packages, config: config);
}

/// Whether the analyzer finds a package config for [dir] by itself.
bool _hasOwnConfig(String dir) =>
    _selfAndAncestors(dir).any((d) => File(p.join(d, '.dart_tool', 'package_config.json')).existsSync());

String _findPackageRoot(String path) {
  for (final dir in _selfAndAncestors(path)) {
    if (File(p.join(dir, 'pubspec.yaml')).existsSync()) return dir;
  }
  throw WorkspaceException('No pubspec.yaml found in $path or any folder above it. Point api_atlas at a Dart package.');
}

Pubspec _resolutionRoot(Pubspec start) {
  if (!start.isWorkspaceMember) return start;
  for (final dir in _selfAndAncestors(p.dirname(start.dir))) {
    final pubspec = Pubspec.tryRead(dir);
    if (pubspec != null && pubspec.workspace != null) return pubspec;
  }
  throw WorkspaceException(
    '${start.dir} has `resolution: workspace`, but no folder above it has a pubspec.yaml with a `workspace:` '
    'list. Add the package to its workspace root, or remove `resolution: workspace`.',
  );
}

/// [config] with [extra] added to its `include_packages`, each name once.
AtlasConfig _withIncluded(AtlasConfig config, List<String> extra) {
  if (extra.isEmpty) return config;
  return AtlasConfig(
    includePackages: {...config.includePackages, ...extra}.toList(),
    excludeHosts: config.excludeHosts,
    excludePaths: config.excludePaths,
    firstPartyHosts: config.firstPartyHosts,
  );
}

AtlasConfig _readConfig(String dir) {
  final file = File(p.join(dir, AtlasConfig.fileName));
  if (!file.existsSync()) return const AtlasConfig();
  return AtlasConfig.parse(file.readAsStringSync(), path: file.path);
}

/// The folder path dependencies may not leave: the nearest git root, or the
/// outermost folder with a pubspec.yaml when there is no git checkout.
String _repoBoundary(String dir) {
  String? outermost;
  for (final candidate in _selfAndAncestors(dir)) {
    if (FileSystemEntity.typeSync(p.join(candidate, '.git')) != FileSystemEntityType.notFound) return candidate;
    if (File(p.join(candidate, 'pubspec.yaml')).existsSync()) outermost = candidate;
  }
  return outermost ?? dir;
}

Iterable<String> _members(Pubspec pubspec) sync* {
  if (pubspec.workspace case final entries?) {
    yield* matchPackageDirs(pubspec.dir, entries);
  }
  final melos = _melosConfig(pubspec);
  if (melos != null) {
    yield* matchPackageDirs(pubspec.dir, melos.packages, ignore: melos.ignore);
  }
}

({List<String> packages, List<String> ignore})? _melosConfig(Pubspec pubspec) {
  final melosFile = File(p.join(pubspec.dir, 'melos.yaml'));
  final fromFile = melosFile.existsSync() ? readMelosConfig(melosFile) : null;
  return fromFile ?? pubspec.melos;
}

/// Pub workspace members of [root] by package name. Members depend on each
/// other by name alone, without a `path:`.
Map<String, String> _workspaceMembersByName(Pubspec root, List<String>? knownMembers) {
  final entries = root.workspace;
  if (entries == null) return const {};
  return {
    for (final dir in knownMembers ?? matchPackageDirs(root.dir, entries))
      if (Pubspec.tryRead(dir) case final member?) member.name: member.dir,
  };
}

Iterable<String> _localDependencies(Pubspec pubspec, Map<String, String> workspaceMembers) sync* {
  for (final (:name, :path) in pubspec.dependencies) {
    if (path != null) {
      yield p.normalize(p.join(pubspec.dir, path));
    } else if (workspaceMembers[name] case final dir?) {
      yield dir;
    }
  }
}

String _locateIncluded(String name, PackageConfig packageConfig) {
  final root = packageConfig.rootOf(name);
  if (root == null) {
    throw WorkspaceException(
      '`$name` is listed in include_packages but is not in ${packageConfig.path}. Add it to the app\'s '
      'dependencies and run `dart pub get` (or `flutter pub get`), or remove it from ${AtlasConfig.fileName}.',
    );
  }
  return root;
}

bool _isWithin(String parent, String child) => p.equals(parent, child) || p.isWithin(parent, child);

Iterable<String> _selfAndAncestors(String dir) sync* {
  var current = dir;
  while (true) {
    yield current;
    final parent = p.dirname(current);
    if (parent == current) return;
    current = parent;
  }
}
