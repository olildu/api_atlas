import 'dart:io';

import 'package:path/path.dart' as p;

import '../inventory/operation.dart';

/// Annotation levels GitHub shows on a pull request.
enum AnnotationLevel { error, warning, notice }

/// One GitHub Actions workflow command, such as
/// `::warning file=lib/api.dart,line=12,col=5,title=Slow::Sent in a loop`.
///
/// [file] has to be relative to the repository root; see [githubPrefix].
String annotation(AnnotationLevel level, String message, {String? title, String? file, int? line, int? col}) {
  final properties = [
    if (file != null) 'file=${escapeProperty(file)}',
    if (line != null) 'line=$line',
    if (col != null) 'col=$col',
    if (title != null) 'title=${escapeProperty(title)}',
  ];
  return '::${level.name}${properties.isEmpty ? '' : ' ${properties.join(',')}'}::${escapeData(message)}';
}

/// An annotation at [location], a path relative to the scanned root. Files
/// from the pub cache can't be pointed at, so they get none.
String annotationAt(
  AnnotationLevel level,
  String message,
  SourceLocation location, {
  String? title,
  String prefix = '',
}) {
  if (location.path.startsWith('package:')) {
    return annotation(level, '$message ($location)', title: title);
  }
  return annotation(
    level,
    message,
    title: title,
    file: prefix.isEmpty ? location.path : '$prefix/${location.path}',
    line: location.line,
    col: location.column,
  );
}

/// Escapes a workflow command's message.
String escapeData(String text) => text.replaceAll('%', '%25').replaceAll('\r', '%0D').replaceAll('\n', '%0A');

/// Escapes a workflow command's property value.
String escapeProperty(String text) => escapeData(text).replaceAll(':', '%3A').replaceAll(',', '%2C');

/// The path from the git checkout holding [root] to [root], with forward
/// slashes: `''` when [root] is the checkout itself, `app` when the project
/// is in an `app` folder. GitHub wants annotation paths relative to the
/// checkout, while locations are relative to the scanned root. Outside a
/// checkout it is `''`.
String githubPrefix(String root) {
  final absolute = p.normalize(p.absolute(root));
  for (var dir = absolute; ; dir = p.dirname(dir)) {
    if (FileSystemEntity.typeSync(p.join(dir, '.git')) != FileSystemEntityType.notFound) {
      final relative = p.relative(absolute, from: dir);
      return relative == '.' ? '' : p.split(relative).join('/');
    }
    if (p.dirname(dir) == dir) return '';
  }
}
