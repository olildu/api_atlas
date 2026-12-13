import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/constant/value.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';

import '../flow/facts.dart';
import '../flow/ids.dart';
import '../flow/template.dart';
import 'declared_api.dart';

/// Adds Chopper service methods in [unit] to [facts] as declared wrappers.
///
/// A method's URL is the `@ChopperApi` base URL joined with the path of its
/// `@Get`, `@Post`, ... or `@Method` annotation, with each `{name}` taken
/// from the parameter annotated `@Path('name')` and the names of `@Query`
/// parameters added. The `ChopperClient` a service is listed in gives the
/// base URL in front, when there is only one.
void collectChopper(ResolvedUnitResult unit, FileFacts facts) {
  for (final fragment in unit.libraryFragment.classes) {
    final service = fragment.element;
    final api = _annotations(service.metadata).where((a) => _typeName(a) == 'ChopperApi').firstOrNull;
    if (api == null) continue;
    final baseUrl = constantString(api, 'baseUrl') ?? '';
    for (final method in service.methods) {
      final request = _annotations(method.metadata).map(_request).nonNulls.firstOrNull;
      if (request == null) continue;
      final query = _queryNames(method);
      facts.declaredWrappers[idOf(method)] = Wrapper(
        url:
            urlTemplate(joinUrl(baseUrl, request.path), _pathParameters(method)) +
            Template.text(query.isEmpty ? '' : '?${query.map((n) => '$n=').join('&')}'),
        method: Template.text(request.verb.toUpperCase()),
        client: 'chopper',
        via: const [],
        endpoint: Template([VarRef(chopperClientId(service))]),
      );
    }
  }
}

/// The id under which the base URL of the client a service is listed in is
/// kept.
String chopperClientId(InterfaceElement service) => 'di:chopper:${idOf(service)}';

/// `ChopperClient(baseUrl: ..., services: [...])`: the base URL argument and
/// the services it is given, by [chopperClientId]. Null for anything else.
({Expression? baseUrl, List<String> services})? chopperClient(InstanceCreationExpression node) {
  final type = node.constructorName.element?.enclosingElement;
  if (type?.name != 'ChopperClient' || !_isChopper(type!)) return null;
  Expression? named(String name) => [
    for (final a in node.argumentList.arguments)
      if (a is NamedArgument && a.name.lexeme == name) a.argumentExpression,
  ].firstOrNull;
  final services = <String>[];
  if (named('services') case ListLiteral(:final elements)) {
    for (final element in elements) {
      final service = element is Expression ? _serviceOf(element.staticType) : null;
      if (service != null) services.add(chopperClientId(service));
    }
  }
  return (baseUrl: named('baseUrl'), services: services);
}

/// The annotated service behind `UsersService.create()` or the generated
/// `_$UsersService()`.
InterfaceElement? _serviceOf(DartType? type) {
  if (type is! InterfaceType) return null;
  for (final t in [type, ...type.allSupertypes]) {
    if (_annotations(t.element.metadata).any((a) => _typeName(a) == 'ChopperApi')) return t.element;
  }
  return null;
}

bool _isChopper(Element element) => element.library?.uri.toString().startsWith('package:chopper/') ?? false;

Iterable<DartObject> _annotations(Metadata metadata) => [
  for (final annotation in metadata.annotations)
    if (annotation.element case final e? when _isChopper(e)) ?annotation.computeConstantValue(),
];

String? _typeName(DartObject value) => value.type?.element?.name;

/// `@Get(path: '/path')` and the other verbs all extend Chopper's `Method`.
({String verb, String path})? _request(DartObject annotation) {
  if ((constantString(annotation, 'method'), constantString(annotation, 'path')) case (final verb?, final path?)) {
    return (verb: verb, path: path);
  }
  return null;
}

/// Placeholder names mapped to the parameters that fill them.
Map<String, FormalParameterElement> _pathParameters(MethodElement method) => {
  for (final parameter in method.formalParameters)
    for (final path in _annotations(parameter.metadata).where((a) => _typeName(a) == 'Path'))
      ?(_name(path) ?? parameter.name): parameter,
};

List<String> _queryNames(MethodElement method) => [
  for (final parameter in method.formalParameters)
    for (final query in _annotations(parameter.metadata).where((a) => _typeName(a) == 'Query'))
      ?(_name(query) ?? parameter.name),
];

/// The name given to `@Path('id')` or `@Query('q')`; Chopper takes an empty
/// one to mean the parameter's own.
String? _name(DartObject annotation) => switch (constantString(annotation, 'name')) {
  final name? when name.isNotEmpty => name,
  _ => null,
};
