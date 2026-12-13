import 'package:analyzer/dart/constant/value.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:gql/ast.dart';
import 'package:gql/language.dart';
import 'package:path/path.dart' as p;

import 'graphql_document.dart';

// What graphql_codegen generates for an operation `GetUser` in
// `get_user.graphql`, in `get_user.graphql.dart`: the `documentNodeQueryGetUser`
// constant, the `Options$Query$GetUser` options class, the client extension
// methods `query$GetUser` and `watchQuery$GetUser`, the `useQuery$GetUser`
// hook and the `Query$GetUser$Widget` widget. Each sends that one operation.

/// The operation a generated helper or options class sends: its type, as in
/// `QUERY`, and its document. [sends] is false for an options class, which
/// only holds the document. Null for anything else.
({String type, String document, bool sends})? codegenOperation(Element element) {
  final library = element.library;
  if (library == null || !isCodegenOutput(library.firstFragment.source.fullName)) return null;
  final name = element is ConstructorElement ? element.enclosingElement.name : element.name;
  final match = _helper.firstMatch(name ?? '');
  if (match == null) return null;
  final type = _types[match[1] ?? match[3] ?? match[5]]!;
  final operation = match[2] ?? match[4] ?? match[6]!;
  final document = _documents.putIfAbsent('${library.uri}#$type$operation', () => _document(library, type, operation));
  return document == null ? null : (type: type.toUpperCase(), document: document, sends: match[5] == null);
}

final _helper = RegExp(
  r'^(?:(query|watchQuery|useQuery|useWatchQuery|mutate|watchMutation|useMutation|useWatchMutation|subscribe|'
  r'useSubscription)\$(\w+)|(Query|Mutation|Subscription)\$(\w+)\$Widget|(?:Watch)?Options\$(Query|Mutation|'
  r'Subscription)\$(\w+))$',
);

const _types = {
  'query': 'Query',
  'watchQuery': 'Query',
  'useQuery': 'Query',
  'useWatchQuery': 'Query',
  'Query': 'Query',
  'mutate': 'Mutation',
  'watchMutation': 'Mutation',
  'useMutation': 'Mutation',
  'useWatchMutation': 'Mutation',
  'Mutation': 'Mutation',
  'subscribe': 'Subscription',
  'useSubscription': 'Subscription',
  'Subscription': 'Subscription',
};

final _documents = <String, String?>{};

/// Whether [file] is graphql_codegen output, which only repeats the
/// operations its `.graphql` source declares.
bool isCodegenOutput(String file) => file.endsWith('.graphql.dart');

/// Names a file using generated helpers mentions, so it is read even if it
/// names nothing from the GraphQL packages.
final codegenHelperName = RegExp(
  r'^(?:query|watchQuery|mutate|watchMutation|subscribe|useQuery|useWatchQuery|useMutation|useWatchMutation|'
  r'useSubscription)\$\w+$|^(?:Query|Mutation|Subscription)\$\w+\$Widget$|^(?:Watch)?Options\$|^documentNode',
);

/// The generated `documentNode<Type><Name>` constant, or else the operation in
/// the `.graphql` file the library was generated from.
String? _document(LibraryElement library, String type, String operation) {
  final constant = library.getTopLevelVariable('documentNode$type$operation')?.computeConstantValue();
  if (constant != null) {
    if (constantDocument(constant) case final document?) return document;
  }
  final file = library.firstFragment.source.fullName;
  final source = p.join(p.dirname(file), p.basename(file).replaceFirst(RegExp(r'\.dart$'), ''));
  return documentFromFiles([source], operation);
}

/// The text of a constant gql `DocumentNode`, such as one graphql_codegen
/// generates. Null when [value] is something else.
String? constantDocument(DartObject value) {
  if (value.type?.element?.name != 'DocumentNode' ||
      !(value.type?.element?.library?.uri.toString().startsWith('package:gql/') ?? false)) {
    return null;
  }
  try {
    final node = _node(value);
    return node is DocumentNode && node.definitions.isNotEmpty ? printNode(node) : null;
  } on _Unknown {
    return null;
  }
}

/// Rebuilds the gql AST node a constant holds, for the parts an executable
/// document uses.
Node? _node(DartObject? o) {
  if (o == null || o.isNull) return null;
  NameNode nameOf(String field) => _node(_field(o, field)) as NameNode;
  List<T> listOf<T>(String field) => [for (final e in _field(o, field)?.toListValue() ?? const []) _node(e) as T];
  return switch (o.type?.element?.name) {
    'DocumentNode' => DocumentNode(definitions: listOf('definitions')),
    'OperationDefinitionNode' => OperationDefinitionNode(
      type: OperationType.values[_field(_field(o, 'type'), 'index')?.toIntValue() ?? 0],
      name: _node(_field(o, 'name')) as NameNode?,
      variableDefinitions: listOf('variableDefinitions'),
      directives: listOf('directives'),
      selectionSet: _node(_field(o, 'selectionSet')) as SelectionSetNode,
    ),
    'FragmentDefinitionNode' => FragmentDefinitionNode(
      name: nameOf('name'),
      typeCondition: _node(_field(o, 'typeCondition')) as TypeConditionNode,
      directives: listOf('directives'),
      selectionSet: _node(_field(o, 'selectionSet')) as SelectionSetNode,
    ),
    'SelectionSetNode' => SelectionSetNode(selections: listOf('selections')),
    'FieldNode' => FieldNode(
      alias: _node(_field(o, 'alias')) as NameNode?,
      name: nameOf('name'),
      arguments: listOf('arguments'),
      directives: listOf('directives'),
      selectionSet: _node(_field(o, 'selectionSet')) as SelectionSetNode?,
    ),
    'FragmentSpreadNode' => FragmentSpreadNode(name: nameOf('name'), directives: listOf('directives')),
    'InlineFragmentNode' => InlineFragmentNode(
      typeCondition: _node(_field(o, 'typeCondition')) as TypeConditionNode?,
      directives: listOf('directives'),
      selectionSet: _node(_field(o, 'selectionSet')) as SelectionSetNode,
    ),
    'TypeConditionNode' => TypeConditionNode(on: _node(_field(o, 'on')) as NamedTypeNode),
    'ArgumentNode' => ArgumentNode(name: nameOf('name'), value: _node(_field(o, 'value')) as ValueNode),
    'DirectiveNode' => DirectiveNode(name: nameOf('name'), arguments: listOf('arguments')),
    'VariableDefinitionNode' => VariableDefinitionNode(
      variable: _node(_field(o, 'variable')) as VariableNode,
      type: _node(_field(o, 'type')) as TypeNode,
      defaultValue: _node(_field(o, 'defaultValue')) as DefaultValueNode? ?? const DefaultValueNode(value: null),
      directives: listOf('directives'),
    ),
    'DefaultValueNode' => DefaultValueNode(value: _node(_field(o, 'value')) as ValueNode?),
    'NamedTypeNode' => NamedTypeNode(name: nameOf('name'), isNonNull: _bool(o, 'isNonNull')),
    'ListTypeNode' => ListTypeNode(type: _node(_field(o, 'type')) as TypeNode, isNonNull: _bool(o, 'isNonNull')),
    'VariableNode' => VariableNode(name: nameOf('name')),
    'IntValueNode' => IntValueNode(value: _string(o, 'value') ?? '0'),
    'FloatValueNode' => FloatValueNode(value: _string(o, 'value') ?? '0'),
    'StringValueNode' => StringValueNode(value: _string(o, 'value') ?? '', isBlock: _bool(o, 'isBlock')),
    'BooleanValueNode' => BooleanValueNode(value: _bool(o, 'value')),
    'NullValueNode' => const NullValueNode(),
    'EnumValueNode' => EnumValueNode(name: nameOf('name')),
    'ListValueNode' => ListValueNode(values: listOf('values')),
    'ObjectValueNode' => ObjectValueNode(fields: listOf('fields')),
    'ObjectFieldNode' => ObjectFieldNode(name: nameOf('name'), value: _node(_field(o, 'value')) as ValueNode),
    'NameNode' => NameNode(value: _string(o, 'value') ?? ''),
    _ => throw const _Unknown(),
  };
}

class _Unknown implements Exception {
  const _Unknown();
}

/// A field of a constant, looking through its superclasses.
DartObject? _field(DartObject? object, String field) {
  for (DartObject? o = object; o != null; o = o.getField('(super)')) {
    if (o.getField(field) case final value?) return value;
  }
  return null;
}

String? _string(DartObject o, String field) => _field(o, field)?.toStringValue();

bool _bool(DartObject o, String field) => _field(o, field)?.toBoolValue() ?? false;
