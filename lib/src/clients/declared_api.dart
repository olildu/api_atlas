import 'package:analyzer/dart/constant/value.dart';
import 'package:analyzer/dart/element/element.dart';

import '../flow/ids.dart';
import '../flow/template.dart';

// Helpers for clients declared by annotating an interface, as Retrofit and
// Chopper do.

/// Reads a string field of a constant, looking through its superclasses.
String? constantString(DartObject object, String field) {
  for (DartObject? o = object; o != null; o = o.getField('(super)')) {
    if (o.getField(field) case final value?) return value.toStringValue();
  }
  return null;
}

final _absolute = RegExp(r'^[a-z][a-z0-9+.-]*://', caseSensitive: false);

/// [path] after [baseUrl], with one slash between them. A full URL in [path]
/// stands alone.
String joinUrl(String baseUrl, String path) {
  if (baseUrl.isEmpty || _absolute.hasMatch(path)) return path;
  return switch ((baseUrl.endsWith('/'), path.startsWith('/'))) {
    (true, true) => baseUrl + path.substring(1),
    (false, false) when path.isNotEmpty => '$baseUrl/$path',
    _ => baseUrl + path,
  };
}

final _placeholder = RegExp(r'\{([^{}]+)\}');

/// [url] with each `{name}` taken from the parameter of that name in
/// [parameters], or left as a hole.
Template urlTemplate(String url, Map<String, FormalParameterElement> parameters) {
  final parts = <Part>[];
  var start = 0;
  for (final match in _placeholder.allMatches(url)) {
    if (match.start > start) parts.add(Text(url.substring(start, match.start)));
    final name = match[1]!;
    parts.add(switch (parameters[name]) {
      final parameter? => Param(idOf(parameter), name),
      null => Hole(name),
    });
    start = match.end;
  }
  if (start < url.length) parts.add(Text(url.substring(start)));
  return Template(parts);
}
