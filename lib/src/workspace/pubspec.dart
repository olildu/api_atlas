import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import 'workspace.dart';

typedef MelosConfig = ({List<String> packages, List<String> ignore});

typedef Dependency = ({String name, String? path});

/// The parts of a `pubspec.yaml` that workspace discovery needs.
class Pubspec {
  Pubspec._(this.dir, this._fields, this._overrides);

  /// Reads `pubspec.yaml` in [dir], which must exist.
  factory Pubspec.read(String dir) => tryRead(dir) ?? (throw WorkspaceException('No pubspec.yaml found in $dir.'));

  /// Like [Pubspec.read], but returns null when [dir] has no `pubspec.yaml`.
  static Pubspec? tryRead(String dir) {
    final file = File(p.join(dir, 'pubspec.yaml'));
    if (!file.existsSync()) return null;
    final overrides = File(p.join(dir, 'pubspec_overrides.yaml'));
    return Pubspec._(dir, _readMap(file), overrides.existsSync() ? _readMap(overrides) : const {});
  }

  /// Absolute, normalized path of the folder holding the pubspec.
  final String dir;

  final Map<Object?, Object?> _fields;

  final Map<Object?, Object?> _overrides;

  String get name => switch (_fields['name']) {
    final String name => name,
    _ => p.basename(dir),
  };

  bool get isWorkspaceMember => _fields['resolution'] == 'workspace';

  /// The `workspace:` entries, or null when this isn't a pub workspace root.
  List<String>? get workspace => _strings(_fields['workspace']);

  /// Melos settings kept under `melos:` in the pubspec, if it lists packages.
  MelosConfig? get melos => melosConfigFrom(_fields['melos']);

  /// Names under `dependencies:`, the packages that ship with the app.
  List<String> get mainDependencies => _keys(_fields['dependencies']);

  /// Names under `dev_dependencies:`.
  List<String> get devDependencies => _keys(_fields['dev_dependencies']);

  /// Regular, dev and overridden dependencies, with the `path:` of local ones.
  Iterable<Dependency> get dependencies sync* {
    for (final section in [
      _fields['dependencies'],
      _fields['dev_dependencies'],
      _fields['dependency_overrides'],
      _overrides['dependency_overrides'],
    ]) {
      if (section is! Map) continue;
      for (final MapEntry(:key, :value) in section.entries) {
        final path = value is Map ? value['path'] : null;
        yield (name: '$key', path: path is String ? path : null);
      }
    }
  }
}

/// Reads the package globs from a standalone `melos.yaml`.
MelosConfig? readMelosConfig(File file) => melosConfigFrom(_readMap(file));

MelosConfig? melosConfigFrom(Object? fields) {
  if (fields is! Map) return null;
  final packages = _strings(fields['packages']);
  if (packages == null) return null;
  return (packages: packages, ignore: _strings(fields['ignore']) ?? const []);
}

Map<Object?, Object?> _readMap(File file) {
  final Object? document;
  try {
    document = loadYaml(file.readAsStringSync(), sourceUrl: file.uri);
  } on YamlException catch (e) {
    throw WorkspaceException('Could not parse ${file.path}: ${e.message}. Fix the YAML and try again.');
  }
  return switch (document) {
    null => const {},
    final Map<Object?, Object?> map => map,
    _ => throw WorkspaceException('${file.path} must be a YAML map.'),
  };
}

List<String> _keys(Object? node) => node is Map ? [for (final key in node.keys) '$key'] : const [];

List<String>? _strings(Object? node) => switch (node) {
  final List<Object?> items => items.whereType<String>().toList(),
  _ => null,
};
