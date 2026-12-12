import 'package:analyzer/dart/element/element.dart';

/// Stable string ids for elements, so facts can outlive the analyzer's ASTs
/// and be compared across files.
///
/// Shapes: `package:app/api.dart#ApiClient.get`, `...#ApiClient.get(path)`,
/// `...#baseUrl`.
String idOf(Element element) {
  final e = element.baseElement;
  if (e is FormalParameterElement) {
    final owner = e.enclosingElement;
    return '${owner == null ? '?' : idOf(owner)}(${e.name})';
  }
  final library = e.library?.uri.toString() ?? '';
  return '$library#${qualifiedName(e)}';
}

/// `Class.member`, `Extension.member` or a bare top-level name.
String qualifiedName(Element element) {
  final e = element is PropertyAccessorElement && element.isOriginVariable ? element.variable : element;
  final name = switch (e) {
    ConstructorElement(:final name) =>
      name == null || name == 'new' ? e.enclosingElement.name : '${e.enclosingElement.name}.$name',
    _ => e.name,
  };
  final owner = e.enclosingElement;
  if (e is ConstructorElement || owner is! InstanceElement) return name ?? '?';
  return '${owner.name ?? 'extension'}.$name';
}

/// Absolute path of the file that declares [element], if it comes from source.
String? declaringFile(Element element) => element.baseElement.library?.firstFragment.source.fullName;
