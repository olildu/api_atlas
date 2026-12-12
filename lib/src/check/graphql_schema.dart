import 'dart:convert';
import 'dart:io';

import 'package:gql/ast.dart';
import 'package:gql/language.dart';

import 'openapi.dart';

/// The parts of a GraphQL schema a document is checked against: each type's
/// fields and the type each field returns.
class GraphqlSchema {
  GraphqlSchema({required this.types, required this.roots, this.possibleTypes = const {}});

  /// Field name to the named type it returns (lists and non-null unwrapped),
  /// for object and interface types.
  final Map<String, Map<String, String>> types;

  /// `query`, `mutation` and `subscription` to the root type's name, for the
  /// operations the schema serves.
  final Map<String, String> roots;

  /// Members of each union.
  final Map<String, Set<String>> possibleTypes;

  /// The type [field] of [type] returns, or null when [type] has no such
  /// field. `__typename` is on every type.
  String? fieldType(String type, String field) {
    if (field == '__typename') return 'String';
    return types[type]?[field];
  }

  bool hasFields(String type) => types.containsKey(type);

  /// Reads SDL (`.graphql`, `.graphqls`, `.gql`) or the JSON result of an
  /// introspection query, with or without its `data` wrapper.
  static Future<GraphqlSchema> load(String path) async {
    final file = File(path);
    if (!file.existsSync()) throw SpecException('No schema at $path.');
    final String text;
    try {
      text = await file.readAsString();
    } on FileSystemException catch (e) {
      throw SpecException('Could not read $path: ${e.osError?.message ?? e.message}.');
    }
    return text.trimLeft().startsWith('{') ? _fromIntrospection(text, path) : fromSdl(text, path: path);
  }

  static GraphqlSchema fromSdl(String sdl, {String path = 'schema'}) {
    final DocumentNode document;
    try {
      document = parseString(sdl);
    } on Object catch (e) {
      throw SpecException('$path is not a GraphQL schema: ${e.toString().split('\n').first}');
    }
    final types = <String, Map<String, String>>{};
    final unions = <String, Set<String>>{};
    final roots = <String, String>{};
    void addFields(String type, List<FieldDefinitionNode> fields) {
      final known = types.putIfAbsent(type, () => {});
      for (final field in fields) {
        known[field.name.value] = _named(field.type);
      }
    }

    for (final definition in document.definitions) {
      switch (definition) {
        case ObjectTypeDefinitionNode(:final name, :final fields):
        case ObjectTypeExtensionNode(:final name, :final fields):
        case InterfaceTypeDefinitionNode(:final name, :final fields):
        case InterfaceTypeExtensionNode(:final name, :final fields):
          addFields(name.value, fields);
        case UnionTypeDefinitionNode(:final name, types: final members):
          unions.putIfAbsent(name.value, () => {}).addAll(members.map((t) => t.name.value));
        case SchemaDefinitionNode(:final operationTypes):
        case SchemaExtensionNode(:final operationTypes):
          for (final root in operationTypes) {
            roots[root.operation.name] = root.type.name.value;
          }
        default:
      }
    }
    if (types.isEmpty) throw SpecException('$path defines no object types.');
    // Without a `schema { ... }` block, the roots are the types with the
    // conventional names.
    for (final (operation, type) in const [
      ('query', 'Query'),
      ('mutation', 'Mutation'),
      ('subscription', 'Subscription'),
    ]) {
      if (!roots.containsKey(operation) && types.containsKey(type)) roots[operation] = type;
    }
    return GraphqlSchema(types: types, roots: roots, possibleTypes: unions);
  }

  static GraphqlSchema _fromIntrospection(String text, String path) {
    final Object? json;
    try {
      json = jsonDecode(text);
    } on FormatException catch (e) {
      throw SpecException('$path is not valid JSON: ${e.message}.');
    }
    final schema = switch (json) {
      {'data': {'__schema': final Map<String, Object?> s}} => s,
      {'__schema': final Map<String, Object?> s} => s,
      _ => throw SpecException('$path is JSON but not an introspection result (no __schema).'),
    };
    final types = <String, Map<String, String>>{};
    final unions = <String, Set<String>>{};
    for (final type in (schema['types'] as List? ?? const []).cast<Map<String, Object?>>()) {
      final name = type['name'] as String?;
      if (name == null) continue;
      if (type['fields'] case final List<Object?> fields) {
        types[name] = {
          for (final field in fields.cast<Map<String, Object?>>())
            field['name'] as String: _introspectedName(field['type']) ?? 'Unknown',
        };
      }
      if (type case {'kind': 'UNION', 'possibleTypes': final List<Object?> members}) {
        unions[name] = {for (final m in members.cast<Map<String, Object?>>()) m['name'] as String};
      }
    }
    final roots = <String, String>{
      for (final (operation, key) in const [
        ('query', 'queryType'),
        ('mutation', 'mutationType'),
        ('subscription', 'subscriptionType'),
      ])
        if (schema[key] case {'name': final String type}) operation: type,
    };
    if (types.isEmpty) throw SpecException('$path lists no object types.');
    return GraphqlSchema(types: types, roots: roots, possibleTypes: unions);
  }
}

String _named(TypeNode type) => switch (type) {
  NamedTypeNode(:final name) => name.value,
  ListTypeNode(:final type) => _named(type),
  _ => 'Unknown',
};

String? _introspectedName(Object? type) => switch (type) {
  {'name': final String name} => name,
  {'ofType': final Object? inner} => _introspectedName(inner),
  _ => null,
};
