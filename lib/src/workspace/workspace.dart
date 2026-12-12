import 'package:path/path.dart' as p;

import 'config.dart';

/// A Dart package whose `lib/` folder gets scanned.
class Package {
  const Package(this.name, this.root);

  final String name;

  /// Absolute, normalized path of the folder holding `pubspec.yaml`.
  final String root;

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
}

class WorkspaceException implements Exception {
  WorkspaceException(this.message);

  final String message;

  @override
  String toString() => message;
}
