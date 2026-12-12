import 'dart:io';

import 'package:glob/glob.dart';
import 'package:path/path.dart' as p;

const _skippedDirs = {'build', 'node_modules'};

/// Package folders under [root] matching any of [patterns] and none of
/// [ignore], as used by pub workspaces and melos. Patterns are relative to
/// [root] and may be plain paths or globs such as `packages/**`.
List<String> matchPackageDirs(String root, List<String> patterns, {List<String> ignore = const []}) {
  final include = patterns.map(_cleanPattern).toList();
  final exclude = [for (final pattern in ignore) Glob(_cleanPattern(pattern), context: p.url)];
  final candidates = include.every(_isLiteral) ? include : _packageDirsBelow(root);
  final matchers = [for (final pattern in include) Glob(pattern, context: p.url)];

  return [
    for (final relative in candidates)
      if (matchers.any((glob) => glob.matches(relative)) &&
          !exclude.any((glob) => glob.matches(relative)) &&
          File(p.join(root, relative, 'pubspec.yaml')).existsSync())
        p.normalize(p.join(root, relative)),
  ];
}

String _cleanPattern(String pattern) => p.url.normalize(pattern.replaceAll(r'\', '/'));

bool _isLiteral(String pattern) => !pattern.contains(RegExp(r'[*?\[\]{}]'));

/// Every folder below [root] holding a `pubspec.yaml`, relative to [root] with
/// `/` separators. Hidden folders and build output are skipped.
List<String> _packageDirsBelow(String root) {
  final found = <String>[];
  void visit(Directory dir) {
    final List<FileSystemEntity> entries;
    try {
      entries = dir.listSync(followLinks: false);
    } on FileSystemException {
      return;
    }
    for (final entity in entries) {
      if (entity is! Directory) continue;
      final name = p.basename(entity.path);
      if (name.startsWith('.') || _skippedDirs.contains(name)) continue;
      if (File(p.join(entity.path, 'pubspec.yaml')).existsSync()) {
        found.add(p.split(p.relative(entity.path, from: root)).join('/'));
      }
      visit(entity);
    }
  }

  visit(Directory(root));
  return found;
}
