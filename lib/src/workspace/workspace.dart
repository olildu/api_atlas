import 'package:path/path.dart' as p;

import 'config.dart';

/// A Dart package whose `lib/` folder gets scanned.
class Package {
  const Package(this.name, this.root, {this.packagesFile});

  final String name;

  /// Absolute, normalized path of the folder holding `pubspec.yaml`.
  final String root;

  /// The app's `package_config.json`, for a package that has none of its own:
  /// a git or hosted package from `include_packages`, which lives in the pub
  /// cache and is resolved only as part of the app.
  final String? packagesFile;

  String get libDir => p.join(root, 'lib');

  @override
  String toString() => '$name ($root)';
}

/// Everything one scan looks at: the app, its workspace members, path
/// dependencies, and packages named in `include_packages`.
class Workspace {
  const Workspace({required this.root, required this.packages, required this.config});

  /// Absolute, normalized path the user pointed the tool at. Locations in the
  /// output are relative to it.
  final String root;

  final List<Package> packages;

  final AtlasConfig config;

  List<String> get analysisRoots => [for (final pkg in packages) pkg.libDir];

  /// Roots resolved with their own package config, and roots of packages
  /// that borrow the app's, keyed by that config's path.
  List<String> get ownRoots => [
    for (final pkg in packages)
      if (pkg.packagesFile == null) pkg.libDir,
  ];

  Map<String, List<String>> get borrowedRoots {
    final roots = <String, List<String>>{};
    for (final pkg in packages) {
      if (pkg.packagesFile case final file?) (roots[file] ??= []).add(pkg.libDir);
    }
    return roots;
  }
}

class WorkspaceException implements Exception {
  WorkspaceException(this.message);

  final String message;

  @override
  String toString() => message;
}
