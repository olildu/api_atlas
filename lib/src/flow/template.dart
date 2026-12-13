/// A value built from a URL expression: literal text mixed with placeholders
/// that are filled in later, when the solver knows more.
final class Template {
  const Template(this.parts);

  Template.text(String value) : parts = [Text(value)];

  Template.hole(String name, {bool opaque = false}) : parts = [Hole(name, opaque: opaque)];

  /// Any one of [options], as from `flag ? '/a' : '/b'` or a switch.
  factory Template.oneOf(Iterable<Template> options) {
    final distinct = <String, Template>{for (final o in options) o.render(): o};
    return distinct.length == 1 ? distinct.values.single : Template([Choice(distinct.values.toList())]);
  }

  final List<Part> parts;

  bool get isEmpty => parts.isEmpty;

  bool get hasParam => parts.any(
    (p) => switch (p) {
      Param() => true,
      Choice(:final options) => options.any((o) => o.hasParam),
      _ => false,
    },
  );

  /// Whether a parameter decides which URL this is, rather than filling a
  /// value inside it. That is what makes a function a wrapper. A base URL in
  /// front doesn't count: in `'$base$path'` and `'https://api.example.com$path'`
  /// the path parameter still decides the URL. One inside a host name, as in
  /// `'https://$region.example.com/users'`, is only a value in it.
  bool get startsWithParam => alternatives().any((t) {
    final prefix = StringBuffer();
    final parts = t.compact.parts;
    for (final (index, part) in parts.indexed) {
      if (part is Param) {
        final next = parts.elementAtOrNull(index + 1);
        return !(prefix.toString().contains('://') && next is Text && !next.value.startsWith(_hostEnd));
      }
      if (part is Text) prefix.write(part.value);
      if (!_baseOnly.hasMatch(prefix.toString())) return false;
    }
    return false;
  });

  static final _hostEnd = RegExp('[/?#:]');

  static final _baseOnly = RegExp(r'^([a-z][a-z0-9+.-]*:(//[^/?#]*)?)?/?$', caseSensitive: false);

  bool get isOpaque => parts.isEmpty || (parts.first is Hole && (parts.first as Hole).opaque);

  bool get isPlainText => parts.every((p) => p is Text);

  /// The same template with adjacent text joined and empty text dropped, so
  /// `'' + '$base' + '/' + 'users'` reads as `{base}/users`.
  Template get compact {
    final out = <Part>[];
    for (final part in parts) {
      if (part is Text) {
        if (part.value.isEmpty) continue;
        if (out.lastOrNull case Text(:final value)) {
          out.last = Text(value + part.value);
          continue;
        }
      }
      out.add(part);
    }
    return Template(out);
  }

  Template operator +(Template other) => Template([...parts, ...other.parts]);

  /// Replaces parameters with [env] values. A parameter missing from [env]
  /// becomes an opaque hole: the caller passed nothing we could follow.
  Template substitute(Map<String, Template> env) => map(
    (part) => switch (part) {
      Param(:final id, :final name) => env[id] ?? Template.hole(name, opaque: true),
      _ => null,
    },
  );

  /// Turns any remaining parameters into named holes.
  Template closed() => map((part) => part is Param ? Template.hole(part.name) : null);

  /// Rebuilds the template, replacing each part for which [replace] returns a
  /// template. Choices and call arguments are rebuilt recursively.
  Template map(Template? Function(Part part) replace) =>
      Template([for (final part in parts) ..._mapPart(part, replace)]);

  static List<Part> _mapPart(Part part, Template? Function(Part part) replace) {
    if (part is Choice) {
      return [
        Choice([for (final option in part.options) option.map(replace)]),
      ];
    }
    final replaced = replace(part);
    if (replaced != null) return replaced.parts;
    if (part case Call(:final callee, :final args)) {
      return [
        Call(callee, {for (final MapEntry(:key, :value) in args.entries) key: value.map(replace)}),
      ];
    }
    return [part];
  }

  /// Every concrete value this template can take, with choices expanded.
  /// Capped, since each conditional doubles the count.
  List<Template> alternatives({int limit = 16}) {
    var results = [const Template([])];
    for (final part in parts) {
      if (part is Choice) {
        results = [
          for (final prefix in results)
            for (final option in part.options)
              for (final suffix in option.alternatives(limit: limit)) prefix + suffix,
        ].take(limit).toList();
      } else {
        results = [
          for (final prefix in results) prefix + Template([part]),
        ];
      }
    }
    return results;
  }

  String render() {
    final out = StringBuffer();
    for (final part in parts) {
      out.write(switch (part) {
        Text(:final value) => value,
        Hole(:final name) || Param(:final name) => '{$name}',
        VarRef(:final id) || Call(callee: final id) => '{${shortName(id)}}',
        Choice(:final options) => options.map((o) => o.render()).join(' | '),
      });
    }
    return out.toString();
  }

  @override
  String toString() => render();

  /// Each part: a string for text, or a map naming its kind.
  List<Object?> toJson() => [
    for (final part in parts)
      switch (part) {
        Text(:final value) => value,
        Hole(:final name, :final opaque) => {'hole': name, if (opaque) 'opaque': true},
        Param(:final id, :final name) => {'param': id, 'name': name},
        VarRef(:final id) => {'var': id},
        Call(:final callee, :final args) => {
          'call': callee,
          'args': {for (final MapEntry(:key, :value) in args.entries) key: value.toJson()},
        },
        Choice(:final options) => {
          'oneOf': [for (final o in options) o.toJson()],
        },
      },
  ];

  factory Template.fromJson(Object? json) => Template([
    for (final part in json as List)
      switch (part) {
        final String value => Text(value),
        {'hole': final String name} => Hole(name, opaque: part['opaque'] == true),
        {'param': final String id, 'name': final String name} => Param(id, name),
        {'var': final String id} => VarRef(id),
        {'call': final String callee, 'args': final Map<String, Object?> args} => Call(callee, {
          for (final MapEntry(:key, :value) in args.entries) key: Template.fromJson(value),
        }),
        {'oneOf': final List<Object?> options} => Choice([for (final o in options) Template.fromJson(o)]),
        _ => throw FormatException('Unknown template part $part'),
      },
  ]);
}

sealed class Part {
  const Part();
}

final class Text extends Part {
  const Text(this.value);
  final String value;
}

/// A runtime value. [opaque] holes stand for a whole URL we couldn't follow;
/// the others are path parameters like `{id}`.
final class Hole extends Part {
  const Hole(this.name, {this.opaque = false});
  final String name;
  final bool opaque;
}

/// A parameter of the function the template was built in.
final class Param extends Part {
  const Param(this.id, this.name);
  final String id;
  final String name;
}

/// A top-level variable or field whose initializer lives in another file.
final class VarRef extends Part {
  const VarRef(this.id);
  final String id;
}

/// A call to a function or getter in the workspace that may build a URL.
final class Call extends Part {
  const Call(this.callee, this.args);
  final String callee;
  final Map<String, Template> args;
}

final class Choice extends Part {
  const Choice(this.options);
  final List<Template> options;
}

/// The last segment of an element id, for display.
String shortName(String id) {
  final start = id.lastIndexOf(RegExp('[#.(]')) + 1;
  final end = id.endsWith(')') ? id.length - 1 : id.length;
  return id.substring(start, end);
}
