import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'workspace.dart';

/// Finds a Dart SDK whose `dart:` libraries the analyzer can read.
///
/// Running under `dart`, the VM's own SDK is used. A compiled binary has no
/// SDK next to it, so it falls back to `DART_SDK`, then the Flutter SDK the
/// project was resolved with, then the `dart` on PATH.
String findSdk(Workspace workspace) {
  final candidates = [
    Platform.environment['DART_SDK'],
    p.dirname(p.dirname(Platform.resolvedExecutable)),
    _projectFlutterSdk(workspace),
    _sdkOnPath(),
  ];
  for (final candidate in candidates) {
    if (candidate != null && _isSdk(candidate)) return p.normalize(candidate);
  }
  throw WorkspaceException(
    'Could not find a Dart SDK. Set DART_SDK to the folder that contains `bin/dart` and `lib/core`, '
    'or put `dart` on your PATH.',
  );
}

bool _isSdk(String dir) =>
    File(p.join(dir, 'version')).existsSync() && Directory(p.join(dir, 'lib', 'core')).existsSync();

/// `<flutter>/bin/cache/dart-sdk`, found through the `flutter` entry in the
/// project's package config.
String? _projectFlutterSdk(Workspace workspace) {
  for (final dir in [workspace.root, ..._ancestors(workspace.root)]) {
    final file = File(p.join(dir, '.dart_tool', 'package_config.json'));
    if (!file.existsSync()) continue;
    try {
      final json = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
      for (final entry in (json['packages'] as List).cast<Map<String, Object?>>()) {
        if (entry['name'] != 'flutter') continue;
        final root = file.parent.uri.resolve(entry['rootUri'] as String).toFilePath();
        return p.join(p.dirname(p.dirname(root)), 'bin', 'cache', 'dart-sdk');
      }
    } on FormatException {
      return null;
    }
    return null;
  }
  return null;
}

String? _sdkOnPath() {
  final separator = Platform.isWindows ? ';' : ':';
  final names = Platform.isWindows ? ['dart.exe', 'dart.bat'] : ['dart'];
  for (final dir in (Platform.environment['PATH'] ?? '').split(separator)) {
    for (final name in names) {
      final file = File(p.join(dir, name));
      if (!file.existsSync()) continue;
      final bin = p.dirname(file.resolveSymbolicLinksSync());
      final direct = p.dirname(bin);
      if (_isSdk(direct)) return direct;
      final viaFlutter = p.join(bin, 'cache', 'dart-sdk');
      if (_isSdk(viaFlutter)) return viaFlutter;
    }
  }
  return null;
}

Iterable<String> _ancestors(String dir) sync* {
  for (var current = p.dirname(dir); current != p.dirname(current); current = p.dirname(current)) {
    yield current;
  }
}
