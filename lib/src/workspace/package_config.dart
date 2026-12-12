import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'workspace.dart';

/// The resolved `.dart_tool/package_config.json` of a package or pub
/// workspace root.
class PackageConfig {
  PackageConfig._(this.path, this._roots);

  /// Reads the package config of the project resolved at [dir].
  ///
  /// Throws a [WorkspaceException] asking the user to run `pub get` when the
  /// project hasn't been resolved.
  factory PackageConfig.read(String dir) {
    final file = File(p.join(dir, '.dart_tool', 'package_config.json'));
    if (!file.existsSync()) {
      throw WorkspaceException(
        'No .dart_tool/package_config.json in $dir. Run `dart pub get` (or `flutter pub get` for a Flutter app) '
        'in that folder first; api_atlas reads the resolved packages and never runs pub itself.',
      );
    }
    return PackageConfig._(file.path, _parseRoots(file));
  }

  /// Path of the `package_config.json` file.
  final String path;

  final Map<String, String> _roots;

  /// Absolute root folder of the package called [name], or null if the
  /// project doesn't depend on it.
  String? rootOf(String name) => _roots[name];

  /// Every package the project resolved, its own included.
  Iterable<String> get names => _roots.keys;
}

Map<String, String> _parseRoots(File file) {
  final Object? json;
  try {
    json = jsonDecode(file.readAsStringSync());
  } on FormatException catch (e) {
    throw WorkspaceException('Could not parse ${file.path}: ${e.message}. Run `dart pub get` again to rewrite it.');
  }
  final packages = switch (json) {
    {'packages': final List<Object?> packages} => packages,
    _ => throw WorkspaceException('${file.path} has no `packages` list. Run `dart pub get` again to rewrite it.'),
  };
  return {
    for (final entry in packages)
      if (entry case {'name': final String name, 'rootUri': final String rootUri})
        name: p.normalize(p.fromUri(file.absolute.uri.resolve(rootUri))),
  };
}
