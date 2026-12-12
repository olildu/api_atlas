import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/constant/value.dart';
import 'package:analyzer/dart/element/element.dart';

import '../flow/facts.dart';
import '../flow/ids.dart';
import '../flow/template.dart';

/// Adds Retrofit interface methods in [unit] to [facts] as declared wrappers.
///
/// A method's URL is the `@RestApi` base URL joined with the path of its
/// `@GET`, `@POST`, ... or `@Method` annotation, with each `{name}` taken from
/// the parameter annotated `@Path('name')`.
void collectRetrofit(ResolvedUnitResult unit, FileFacts facts) {
  for (final fragment in unit.libraryFragment.classes) {
    final api = fragment.element;
    final restApi = _annotations(api.metadata).where((a) => _typeName(a) == 'RestApi').firstOrNull;
    if (restApi == null) continue;
    final baseUrl = _string(restApi, 'baseUrl') ?? '';
    for (final method in api.methods) {
      final request = _annotations(method.metadata).map(_request).nonNulls.firstOrNull;
      if (request == null) continue;
      facts.declaredWrappers[idOf(method)] = Wrapper(
        url: _template(_join(baseUrl, request.path), _pathParameters(method)),
        method: Template.text(request.verb.toUpperCase()),
        client: 'dio',
        via: const [],
      );
    }
  }
}

Iterable<DartObject> _annotations(Metadata metadata) => [
  for (final annotation in metadata.annotations)
    if (annotation.element?.library?.uri.toString().startsWith('package:retrofit/') ?? false)
      ?annotation.computeConstantValue(),
];

String? _typeName(DartObject value) => value.type?.element?.name;

/// `@GET('/path')` and the other verbs all extend Retrofit's `Method`.
({String verb, String path})? _request(DartObject annotation) {
  if ((_string(annotation, 'method'), _string(annotation, 'path')) case (final verb?, final path?)) {
    return (verb: verb, path: path);
  }
  return null;
}

/// Placeholder names mapped to the parameters that fill them.
Map<String, FormalParameterElement> _pathParameters(MethodElement method) => {
  for (final parameter in method.formalParameters)
    for (final path in _annotations(parameter.metadata).where((a) => _typeName(a) == 'Path'))
      ?(_string(path, 'value') ?? parameter.name): parameter,
};

/// Reads a string field of a constant, looking through its superclasses.
String? _string(DartObject object, String field) {
  for (DartObject? o = object; o != null; o = o.getField('(super)')) {
    if (o.getField(field) case final value?) return value.toStringValue();
  }
  return null;
}

final _absolute = RegExp(r'^[a-z][a-z0-9+.-]*://', caseSensitive: false);

String _join(String baseUrl, String path) {
  if (baseUrl.isEmpty || _absolute.hasMatch(path)) return path;
  return switch ((baseUrl.endsWith('/'), path.startsWith('/'))) {
    (true, true) => baseUrl + path.substring(1),
    (false, false) when path.isNotEmpty => '$baseUrl/$path',
    _ => baseUrl + path,
  };
}

final _placeholder = RegExp(r'\{([^{}]+)\}');

Template _template(String url, Map<String, FormalParameterElement> parameters) {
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
