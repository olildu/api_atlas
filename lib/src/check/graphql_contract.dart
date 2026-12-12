import 'package:gql/ast.dart';

import '../clients/graphql_document.dart';
import '../inventory/inventory.dart';
import '../inventory/operation.dart';
import 'graphql_schema.dart';

/// A field the schema doesn't have, at [path] in [operation]'s document.
class UnknownField {
  const UnknownField(this.operation, {required this.path, required this.type, required this.field});

  final Operation operation;

  /// Dotted path to the field, such as `me.emial`.
  final String path;

  /// The type that was expected to have [field].
  final String type;
  final String field;
}

class GraphqlReport {
  const GraphqlReport({
    required this.root,
    required this.valid,
    required this.unknownFields,
    required this.unservedOperations,
    required this.partlyChecked,
    required this.unchecked,
    required this.unused,
  });

  final String root;

  /// Operations whose every field is in the schema.
  final List<Operation> valid;

  final List<UnknownField> unknownFields;

  /// Operations of a type the schema doesn't serve, such as a subscription
  /// when the schema has no subscription root.
  final List<Operation> unservedOperations;

  /// Operations whose document didn't parse, usually because part of it is
  /// only known at runtime. Only their top-level fields were checked.
  final List<Operation> partlyChecked;

  /// Operations whose document couldn't be worked out at all.
  final List<Operation> unchecked;

  /// Root fields, as `Query.field`, that no operation selects.
  final List<String> unused;

  int get checked => {...valid, ...unservedOperations, for (final f in unknownFields) f.operation}.length;

  bool get hasProblems => unknownFields.isNotEmpty || unservedOperations.isNotEmpty;
}

/// Checks every GraphQL operation in [inventory] against [schema].
GraphqlReport checkGraphql(Inventory inventory, GraphqlSchema schema) {
  final valid = <Operation>[];
  final unknown = <UnknownField>[];
  final unserved = <Operation>[];
  final partly = <Operation>[];
  final unchecked = <Operation>[];
  final used = <String>{};

  for (final op in inventory.operations) {
    if (!op.isGraphql) continue;
    final document = op.document;
    if (document == null || op.confidence == Confidence.heuristic) {
      unchecked.add(op);
      continue;
    }
    final rootType = schema.roots[op.method.toLowerCase()];
    if (rootType == null) {
      unserved.add(op);
      continue;
    }

    final problems = <UnknownField>[];
    final walked = walkSelections(document, rootType, schema, (f) {
      if (f.path == f.field) used.add('$rootType.${f.field}');
      if (f.returns == null) problems.add(UnknownField(op, path: f.path, type: f.type, field: f.field));
    });
    if (!walked) {
      partly.add(op);
      for (final field in op.fields) {
        used.add('$rootType.$field');
        if (schema.fieldType(rootType, field) == null) {
          problems.add(UnknownField(op, path: field, type: rootType, field: field));
        }
      }
    }
    if (problems.isEmpty) {
      if (!partly.contains(op)) valid.add(op);
    } else {
      unknown.addAll(problems);
    }
  }

  final unused = [
    for (final root in schema.roots.values.toSet())
      for (final field in schema.types[root]?.keys ?? const <String>[])
        if (!field.startsWith('__') && !used.contains('$root.$field')) '$root.$field',
  ]..sort();

  return GraphqlReport(
    root: inventory.root,
    valid: valid,
    unknownFields: unknown,
    unservedOperations: unserved,
    partlyChecked: partly,
    unchecked: unchecked,
    unused: unused,
  );
}

/// A field an operation selects: its dotted [path], the [type] it is
/// selected on, and the type it [returns], null when [type] has no such
/// field.
typedef SelectedField = ({String path, String type, String field, String? returns});

/// Walks the first operation in [document] through [schema] from [rootType]
/// and calls [onField] for each field it selects. Fragments and
/// `... on Type` are followed. Fields of unions and of types the schema
/// doesn't describe are skipped, as is everything below an unknown field.
///
/// Returns false, visiting nothing, when [document] doesn't parse or holds
/// no operation.
bool walkSelections(
  String document,
  String rootType,
  GraphqlSchema schema,
  void Function(SelectedField field) onField,
) {
  final parsed = parseDocument(document);
  final operation = parsed?.definitions.whereType<OperationDefinitionNode>().firstOrNull;
  if (parsed == null || operation == null) return false;
  final fragments = fragmentsOf(parsed);
  void walk(SelectionSetNode selections, String type, String prefix, Set<String> seen) {
    for (final selection in selections.selections) {
      switch (selection) {
        case FieldNode(:final name, :final selectionSet):
          // Unions and types the schema doesn't describe can't be checked.
          if (!schema.hasFields(type)) continue;
          final path = prefix.isEmpty ? name.value : '$prefix.${name.value}';
          final returned = schema.fieldType(type, name.value);
          onField((path: path, type: type, field: name.value, returns: returned));
          if (returned != null && selectionSet != null) walk(selectionSet, returned, path, seen);
        case InlineFragmentNode(:final typeCondition, :final selectionSet):
          walk(selectionSet, typeCondition?.on.name.value ?? type, prefix, seen);
        case FragmentSpreadNode(:final name):
          final fragment = fragments[name.value];
          if (fragment != null && !seen.contains(name.value)) {
            walk(fragment.selectionSet, fragment.typeCondition.on.name.value, prefix, {...seen, name.value});
          }
      }
    }
  }

  walk(operation.selectionSet, rootType, '', const {});
  return true;
}
