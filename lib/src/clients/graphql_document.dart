import 'dart:io';

import 'package:gql/ast.dart';
import 'package:gql/language.dart';
import 'package:path/path.dart' as p;

/// The operation a GraphQL document sends: its type, name and top-level
/// fields.
class GraphqlOperation {
  const GraphqlOperation({required this.type, required this.name, required this.fields});

  /// `query`, `mutation` or `subscription`.
  final String type;

  /// Null for an anonymous operation such as `{ me { id } }`.
  final String? name;

  /// Fields selected at the top level, without aliases or arguments.
  final List<String> fields;
}

/// Reads the first operation in [document].
///
/// This is a scanner, not a parser: documents often interpolate fragments or
/// field names that are only known at runtime (passed here as spaces), and
/// the operation header and top-level fields are all we need. Returns null
/// when the text holds no operation, as with a document made only of
/// fragments.
GraphqlOperation? readOperation(String document) {
  final tokens = _tokens(document);
  var depth = 0;
  for (var i = 0; i < tokens.length; i++) {
    final token = tokens[i];
    if (token == '{') {
      if (depth == 0) return GraphqlOperation(type: 'query', name: null, fields: _fields(tokens, i));
      depth++;
    } else if (token == '}') {
      depth--;
    } else if (depth == 0 && token == 'fragment') {
      i = _skipDefinition(tokens, i);
    } else if (depth == 0 && _types.contains(token)) {
      final next = tokens.elementAtOrNull(i + 1);
      final name = next != null && _name.hasMatch(next) ? next : null;
      final body = tokens.indexOf('{', i);
      return GraphqlOperation(type: token, name: name, fields: body < 0 ? const [] : _fields(tokens, body));
    }
  }
  return null;
}

const _types = {'query', 'mutation', 'subscription'};

final _name = RegExp(r'^[_A-Za-z][_0-9A-Za-z]*$');

/// Names of the selections directly inside the braces opening at [start].
List<String> _fields(List<String> tokens, int start) {
  final fields = <String>[];
  var depth = 0;
  var parens = 0;
  for (var i = start; i < tokens.length; i++) {
    final token = tokens[i];
    switch (token) {
      case '{':
        depth++;
      case '}':
        if (--depth == 0) return fields;
      case '(':
        parens++;
      case ')':
        parens--;
      default:
        if (depth != 1 || parens != 0 || !_name.hasMatch(token)) continue;
        // Spreads, `... on Type` and directives aren't fields.
        if (i > 0 && (tokens[i - 1] == '...' || tokens[i - 1] == 'on' || tokens[i - 1] == '@')) continue;
        // `alias: field` selects `field`.
        if (tokens.elementAtOrNull(i + 1) == ':') continue;
        if (!fields.contains(token)) fields.add(token);
    }
  }
  return fields;
}

int _skipDefinition(List<String> tokens, int start) {
  final open = tokens.indexOf('{', start);
  if (open < 0) return tokens.length;
  var depth = 0;
  for (var i = open; i < tokens.length; i++) {
    if (tokens[i] == '{') depth++;
    if (tokens[i] == '}' && --depth == 0) return i;
  }
  return tokens.length;
}

/// Names, punctuation and `...`; strings and comments are dropped.
List<String> _tokens(String source) => [for (final match in _token.allMatches(source)) ?match.group(1)];

final _token = RegExp(r'#[^\n]*|"""[\s\S]*?"""|"(?:[^"\\\n]|\\.)*"|(\.\.\.|[_A-Za-z][_0-9A-Za-z]*|[{}():@])');

/// [document] without comments and with whitespace collapsed, for comparing
/// two versions of a document.
String normalizeDocument(String document) =>
    document.replaceAll(RegExp(r'#[^\n]*'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

/// Parses [document], or returns null when it isn't valid GraphQL, as when a
/// runtime value left a gap in it.
DocumentNode? parseDocument(String document) {
  try {
    return parseString(document);
  } on Object {
    return null;
  }
}

/// Every field the first operation in [document] selects, as dotted paths
/// such as `me`, `me.id` and `me.owner.name`. Fragments defined in the same
/// document are followed. Null when the document doesn't parse.
Set<String>? fieldPaths(String document) {
  final parsed = parseDocument(document);
  if (parsed == null) return null;
  final operation = parsed.definitions.whereType<OperationDefinitionNode>().firstOrNull;
  if (operation == null) return null;
  final fragments = fragmentsOf(parsed);
  final paths = <String>{};
  void walk(SelectionSetNode selections, String prefix, Set<String> seen) {
    for (final selection in selections.selections) {
      switch (selection) {
        case FieldNode(:final name, :final selectionSet):
          final path = prefix.isEmpty ? name.value : '$prefix.${name.value}';
          paths.add(path);
          if (selectionSet != null) walk(selectionSet, path, seen);
        case InlineFragmentNode(:final selectionSet):
          walk(selectionSet, prefix, seen);
        case FragmentSpreadNode(:final name):
          final fragment = fragments[name.value];
          if (fragment != null && !seen.contains(name.value)) {
            walk(fragment.selectionSet, prefix, {...seen, name.value});
          }
      }
    }
  }

  walk(operation.selectionSet, '', const {});
  return paths;
}

Map<String, FragmentDefinitionNode> fragmentsOf(DocumentNode document) => {
  for (final fragment in document.definitions.whereType<FragmentDefinitionNode>()) fragment.name.value: fragment,
};

/// The document behind a ferry request class such as `GGetUserReq`, read
/// from the `.graphql` file its `.req.gql.dart` was generated from: the
/// operation [name] and the fragments defined beside it. Null when the
/// source file can't be found or has no such operation.
String? ferryDocument(String generatedFile, String name) {
  final base = p.basename(generatedFile).replaceFirst(RegExp(r'\.req\.gql\.dart$'), '');
  final dir = p.dirname(generatedFile);
  return documentFromFiles([
    p.join(dir, '$base.graphql'),
    // ferry writes to a folder beside the sources: `__generated__` by
    // default, or whatever its `output_dir` option names.
    p.join(p.dirname(dir), '$base.graphql'),
  ], name);
}

/// The operation [name] in the first of [files] that declares it, with the
/// fragments defined beside it.
String? documentFromFiles(List<String> files, String name) {
  for (final file in files) {
    final parsed = _graphqlFiles.putIfAbsent(file, () {
      final f = File(file);
      return f.existsSync() ? parseDocument(f.readAsStringSync()) : null;
    });
    if (parsed == null) continue;
    final operation = parsed.definitions.whereType<OperationDefinitionNode>().where((o) => o.name?.value == name);
    if (operation.isEmpty) continue;
    return [
      printNode(operation.first),
      for (final fragment in parsed.definitions.whereType<FragmentDefinitionNode>()) printNode(fragment),
    ].join('\n');
  }
  return null;
}

final _graphqlFiles = <String, DocumentNode?>{};
