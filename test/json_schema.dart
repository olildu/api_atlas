import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// Validates JSON against the schemas in a folder, for the part of JSON
/// Schema 2020-12 those schemas use: `type`, `enum`, `const`, `properties`,
/// `required`, `additionalProperties`, `unevaluatedProperties: false`,
/// `items`, `minimum`, `oneOf`, `anyOf`, `allOf` and `$ref` to a pointer in
/// the same file or another file of the folder. Any other keyword fails, so
/// a schema can't quietly rely on something this doesn't check.
class JsonSchemas {
  JsonSchemas(this.dir);

  final String dir;
  final _files = <String, Map<String, Object?>>{};

  static const _annotations = {r'$schema', r'$id', 'title', 'description', r'$defs'};

  /// Where [value] breaks the schema in [file], as `$.path: problem`. Empty
  /// when it is valid.
  List<String> validate(Object? value, String file) {
    final errors = <String>[];
    _check(value, _load(file), file, r'$', errors);
    return errors;
  }

  Map<String, Object?> _load(String file) =>
      _files.putIfAbsent(file, () => jsonDecode(File(p.join(dir, file)).readAsStringSync()) as Map<String, Object?>);

  (Map<String, Object?>, String) _resolve(String ref, String file) {
    final hash = ref.indexOf('#');
    final target = hash < 0 ? ref : ref.substring(0, hash);
    final pointer = hash < 0 ? '' : ref.substring(hash + 1);
    final inFile = target.isEmpty ? file : target;
    Object? node = _load(inFile);
    for (final segment in pointer.split('/').where((s) => s.isNotEmpty)) {
      node = (node as Map<String, Object?>)[segment.replaceAll('~1', '/').replaceAll('~0', '~')];
      if (node == null) throw ArgumentError('No $ref in $file');
    }
    return (node as Map<String, Object?>, inFile);
  }

  void _check(Object? value, Map<String, Object?> schema, String file, String at, List<String> errors) {
    for (final MapEntry(:key, value: rule) in schema.entries) {
      switch (key) {
        case _ when _annotations.contains(key):
          break;
        case r'$ref':
          final (target, targetFile) = _resolve(rule as String, file);
          _check(value, target, targetFile, at, errors);
        case 'type':
          final types = rule is List ? rule.cast<String>() : [rule as String];
          if (!types.any((t) => _isType(value, t))) errors.add('$at: expected ${types.join(' or ')}, got $value');
        case 'enum':
          if (!(rule as List).contains(value)) errors.add('$at: $value is not one of $rule');
        case 'const':
          if (value != rule) errors.add('$at: expected $rule, got $value');
        case 'minimum':
          if (value is num && value < (rule as num)) errors.add('$at: $value is below $rule');
        case 'required':
          if (value is Map) {
            for (final name in (rule as List).cast<String>()) {
              if (!value.containsKey(name)) errors.add('$at: missing $name');
            }
          }
        case 'properties':
          if (value is Map) {
            for (final MapEntry(key: name, value: property) in (rule as Map<String, Object?>).entries) {
              if (value.containsKey(name)) {
                _check(value[name], property as Map<String, Object?>, file, '$at.$name', errors);
              }
            }
          }
        case 'additionalProperties':
          if (value is Map) {
            final known = (schema['properties'] as Map?)?.keys.toSet() ?? const {};
            for (final MapEntry(key: name, value: property) in value.entries) {
              if (known.contains(name)) continue;
              if (rule == false) {
                errors.add('$at: unexpected $name');
              } else if (rule is Map<String, Object?>) {
                _check(property, rule, file, '$at.$name', errors);
              }
            }
          }
        case 'unevaluatedProperties':
          if (rule != false) throw ArgumentError('Only unevaluatedProperties: false is supported, in $file');
          if (value is Map) {
            final known = _declared(schema, file);
            for (final name in value.keys) {
              if (!known.contains(name)) errors.add('$at: unexpected $name');
            }
          }
        case 'items':
          if (value is List) {
            for (final (index, item) in value.indexed) {
              _check(item, rule as Map<String, Object?>, file, '$at[$index]', errors);
            }
          }
        case 'allOf':
          for (final sub in (rule as List).cast<Map<String, Object?>>()) {
            _check(value, sub, file, at, errors);
          }
        case 'oneOf' || 'anyOf':
          final passing = [
            for (final sub in (rule as List).cast<Map<String, Object?>>())
              if (_passes(value, sub, file)) sub,
          ].length;
          if (key == 'oneOf' ? passing != 1 : passing == 0) {
            errors.add('$at: matches $passing of the $key schemas');
          }
        default:
          throw ArgumentError('Unsupported keyword $key in $file');
      }
    }
  }

  bool _passes(Object? value, Map<String, Object?> schema, String file) {
    final errors = <String>[];
    _check(value, schema, file, r'$', errors);
    return errors.isEmpty;
  }

  /// Property names [schema] declares itself or through `$ref` and `allOf`.
  Set<String> _declared(Map<String, Object?> schema, String file) => {
    ...?(schema['properties'] as Map?)?.keys.cast<String>(),
    if (schema[r'$ref'] case final String ref)
      ...switch (_resolve(ref, file)) {
        (final target, final targetFile) => _declared(target, targetFile),
      },
    for (final sub in (schema['allOf'] as List? ?? const []).cast<Map<String, Object?>>()) ..._declared(sub, file),
  };

  static bool _isType(Object? value, String type) => switch (type) {
    'object' => value is Map,
    'array' => value is List,
    'string' => value is String,
    'integer' => value is int,
    'number' => value is num,
    'boolean' => value is bool,
    'null' => value == null,
    _ => throw ArgumentError('Unknown type $type'),
  };
}
