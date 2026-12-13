import '../check/contract.dart' show pathsMatch;
import '../check/graphql_contract.dart';
import '../check/graphql_schema.dart';
import '../clients/graphql_document.dart';
import '../inventory/inventory.dart';
import '../inventory/operation.dart';

/// What `usage` looks for: a REST call or a GraphQL field.
sealed class UsageTarget {
  const UsageTarget(this.text);

  /// The target as given.
  final String text;

  /// Reads `GET /users/{id}`, `/users/{id}`, `https://api.example.com/users`,
  /// `User.email`, `me.email` or `email`. Null when [text] is none of these.
  static UsageTarget? parse(String text) {
    final trimmed = text.trim();
    final withMethod = RegExp(r'^([A-Za-z]+)\s+(\S+)$').firstMatch(trimmed);
    final url = withMethod?.group(2) ?? trimmed;
    final method = withMethod?.group(1)?.toUpperCase();
    if (url.startsWith('/')) return RestTarget(trimmed, method: method, path: url);
    if (RegExp(r'^https?://([^/]+)(/.*)?$').firstMatch(url) case final m?) {
      return RestTarget(trimmed, method: method, host: m.group(1)!.toLowerCase(), path: m.group(2) ?? '/');
    }
    if (method != null || !RegExp(r'^[_A-Za-z]\w*(\.[_A-Za-z]\w*)*$').hasMatch(trimmed)) return null;
    final segments = trimmed.split('.');
    // `User.email` names a type; `me.email` is a path from the root.
    if (segments.length == 2 && segments.first[0].toUpperCase() == segments.first[0]) {
      return FieldTarget(trimmed, type: segments.first, path: [segments.last]);
    }
    return FieldTarget(trimmed, path: segments);
  }
}

/// A REST call. [method] is null for any method, and [host] null for any
/// backend. Placeholder names in [path] don't matter.
final class RestTarget extends UsageTarget {
  const RestTarget(super.text, {required this.path, this.method, this.host});

  final String? method;
  final String? host;
  final String path;
}

/// A GraphQL field: [type]'s field `path.single` when [type] is set,
/// otherwise the dotted [path], matched against the end of each selected
/// path.
final class FieldTarget extends UsageTarget {
  const FieldTarget(super.text, {required this.path, this.type});

  final String? type;
  final List<String> path;

  String get field => path.last;
}

/// An operation that uses the target. For GraphQL, [fields] are the
/// selected paths that matched, such as `me.email`.
class Use {
  const Use(this.operation, [this.fields = const []]);

  final Operation operation;
  final List<String> fields;
}

/// Where one scan of the app uses the target.
class Usage {
  const Usage({required this.uses, required this.unread});

  final List<Use> uses;

  /// Calls that might use the target but couldn't be read: a URL known only
  /// at runtime, or a GraphQL document that couldn't be worked out in full.
  final List<Operation> unread;
}

/// The root type each GraphQL operation type has when a schema doesn't say.
const _conventionalRoots = {'Query': 'QUERY', 'Mutation': 'MUTATION', 'Subscription': 'SUBSCRIPTION'};

/// Whether [target] is matched by field name alone unless a schema is
/// given: a `Type.field` on a type other than a root.
bool needsSchema(UsageTarget target) =>
    target is FieldTarget && target.type != null && !_conventionalRoots.containsKey(target.type);

/// Finds the operations in [inventory] that use [target]. With [schema], a
/// `Type.field` target is matched on the type each field is selected on;
/// without it, on the field name alone.
Usage findUsage(Inventory inventory, UsageTarget target, {GraphqlSchema? schema}) {
  final uses = <Use>[];
  final unread = <Operation>[];
  for (final op in inventory.operations) {
    switch (target) {
      case RestTarget():
        if (op.isGraphql || op.isSdk) continue;
        if (target.method != null && target.method != op.method && op.method != '?') continue;
        if (_callMatches(op, target)) {
          uses.add(Use(op));
        } else if (op.confidence == Confidence.heuristic) {
          unread.add(op);
        }
      case FieldTarget():
        if (!op.isGraphql) continue;
        final document = op.document;
        if (document == null || op.confidence == Confidence.heuristic) {
          unread.add(op);
          continue;
        }
        final (matched, complete) = _matchFields(op, document, target, schema);
        if (matched.isNotEmpty) {
          uses.add(Use(op, matched));
        } else if (!complete) {
          unread.add(op);
        }
    }
  }
  return Usage(uses: uses, unread: unread);
}

bool _callMatches(Operation op, RestTarget target) {
  if (op.path.isEmpty) return false;
  // A base URL built at runtime, such as `{baseUrl}`, says nothing about the host.
  final base = switch (op.baseUrl) {
    final url? when url.startsWith('http') => Uri.tryParse(url),
    _ => null,
  };
  if (target.host != null && base != null && base.host != target.host) return false;
  final basePath = base?.path ?? '';
  return pathsMatch(op.path, target.path) || (basePath.isNotEmpty && pathsMatch('$basePath${op.path}', target.path));
}

/// The selected paths of [op] that match [target], and whether the whole
/// document was read.
(List<String>, bool) _matchFields(Operation op, String document, FieldTarget target, GraphqlSchema? schema) {
  if (target.type case final type? when schema != null) {
    final root = schema.roots[op.method.toLowerCase()];
    if (root == null) return (const [], true);
    final matched = <String>{};
    final walked = walkSelections(document, root, schema, (f) {
      if (f.type == type && f.field == target.field && f.returns != null) matched.add(f.path);
    });
    if (walked) return (matched.toList()..sort(), true);
    // Only the top-level fields are known.
    return ([if (root == type && op.fields.contains(target.field)) target.field], false);
  }

  final paths = fieldPaths(document);
  final selected = paths ?? op.fields.toSet();
  final bool Function(String path) matches;
  if (target.type case final type?) {
    final rootMethod = _conventionalRoots[type];
    bool fieldMatches(String path) => path == target.field || path.endsWith('.${target.field}');
    matches = rootMethod == null ? fieldMatches : (path) => op.method == rootMethod && path == target.field;
  } else {
    final suffix = target.path.join('.');
    matches = (path) => path == suffix || path.endsWith('.$suffix');
  }
  return ([...selected.where(matches)]..sort(), paths != null);
}

/// Fields of a schema that no operation selects.
class UnusedFields {
  const UnusedFields({required this.byType, required this.unread});

  /// Type name to its unused fields, both sorted.
  final Map<String, List<String>> byType;

  /// Operations whose document couldn't be read in full, so fields they
  /// select may be listed as unused.
  final List<Operation> unread;

  int get count => byType.values.fold(0, (n, fields) => n + fields.length);
}

/// Every field of [schema]'s object and interface types that no GraphQL
/// operation in [inventories] selects.
UnusedFields unusedFields(List<Inventory> inventories, GraphqlSchema schema) {
  final used = <String>{};
  final unread = <Operation>[];
  for (final inventory in inventories) {
    for (final op in inventory.operations) {
      if (!op.isGraphql) continue;
      final document = op.document;
      final root = schema.roots[op.method.toLowerCase()];
      if (document == null || op.confidence == Confidence.heuristic) {
        unread.add(op);
        continue;
      }
      if (root == null) continue;
      final walked = walkSelections(document, root, schema, (f) {
        if (f.returns != null) used.add('${f.type}.${f.field}');
      });
      if (!walked) {
        unread.add(op);
        used.addAll([for (final field in op.fields) '$root.$field']);
      }
    }
  }

  final byType = <String, List<String>>{};
  for (final type in schema.types.keys.toList()..sort()) {
    if (type.startsWith('__')) continue;
    final fields = [
      for (final field in schema.types[type]!.keys)
        if (!field.startsWith('__') && !used.contains('$type.$field')) field,
    ]..sort();
    if (fields.isNotEmpty) byType[type] = fields;
  }
  return UnusedFields(byType: byType, unread: unread);
}
