import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/element/element.dart';

import 'ids.dart';
import 'template.dart';

/// Evaluates URL expressions in one resolved file into [Template]s.
///
/// Anything defined in another file of the workspace becomes a [VarRef] or
/// [Call] for the solver to fill in, so this never needs another file's AST.
class Evaluator {
  Evaluator({required this.isWorkspace, required this.locals, this.onReference});

  /// Whether an element is declared in a scanned package.
  final bool Function(Element element) isWorkspace;

  /// Initializers of local variables in the current file.
  final Map<Element, Expression> locals;

  /// Called for each workspace element a template refers to by id.
  final void Function(Element element)? onReference;

  /// The function whose parameters become [Param]s. Parameters of anything
  /// else, such as closures, are runtime values.
  ExecutableElement? scope;

  int _depth = 0;

  Template? eval(Expression? expression) {
    if (expression == null || _depth > 8) return null;
    _depth++;
    try {
      return _eval(expression.unParenthesized);
    } finally {
      _depth--;
    }
  }

  /// Like [eval], but never null: an expression it can't follow becomes a hole
  /// named after it.
  Template evalOrHole(Expression expression, {bool opaque = true}) =>
      eval(expression) ?? Template.hole(holeName(expression), opaque: opaque);

  Template? _eval(Expression e) => switch (e) {
    SimpleStringLiteral(:final value) => Template.text(value),
    AdjacentStrings(:final strings) => _concat(strings.map(eval)),
    StringInterpolation() => _interpolation(e),
    BinaryExpression(operator: Token(lexeme: '+')) => _concat([eval(e.leftOperand), eval(e.rightOperand)]),
    BinaryExpression(operator: Token(lexeme: '??')) => _ifNull(e),
    ConditionalExpression() => _conditional(e),
    SwitchExpression(:final cases) => _oneOf([for (final c in cases) c.expression]),
    SimpleIdentifier() => _reference(e.element, e),
    PrefixedIdentifier() => _member(e.prefix, e.identifier.name) ?? _reference(e.element, e),
    PropertyAccess() => _member(e.target, e.propertyName.name) ?? _reference(e.propertyName.element, e),
    InstanceCreationExpression() => _creation(e),
    MethodInvocation() => _invocation(e),
    AsExpression(:final expression) => eval(expression),
    _ => null,
  };

  Template? _concat(Iterable<Template?> pieces) {
    final parts = <Part>[];
    for (final piece in pieces) {
      if (piece == null) return null;
      parts.addAll(piece.parts);
    }
    return Template(parts);
  }

  Template _interpolation(StringInterpolation e) {
    final parts = <Part>[];
    for (final element in e.elements) {
      switch (element) {
        case InterpolationString(:final value):
          parts.add(Text(value));
        case InterpolationExpression(:final expression):
          final value = eval(expression);
          // A value we can follow is inlined; anything else is a path parameter.
          parts.addAll(value != null && !value.isOpaque ? value.parts : [Hole(holeName(expression))]);
      }
    }
    return Template(parts);
  }

  /// Both branches are real possibilities, so both are kept. In a wrapper
  /// like `u.host.isEmpty ? resolve(u) : u` the two collapse into one
  /// operation per call site once the caller's URL is filled in.
  Template? _conditional(ConditionalExpression e) {
    final a = eval(e.thenExpression);
    final b = eval(e.elseExpression);
    if (a == null || b == null) return a ?? b;
    return Template.oneOf([a, b]);
  }

  /// `user?.id ?? 'open'` sends either a runtime value or the fallback.
  Template? _ifNull(BinaryExpression e) {
    final fallback = eval(e.rightOperand);
    final value = eval(e.leftOperand) ?? (fallback == null ? null : Template.hole(holeName(e.leftOperand)));
    if (value == null || fallback == null) return value ?? fallback;
    return Template.oneOf([value, fallback]);
  }

  /// Null unless every option can be evaluated; a partial list would hide calls.
  Template? _oneOf(List<Expression> expressions) {
    final options = <Template>[];
    for (final expression in expressions) {
      if (expression is ThrowExpression) continue;
      final value = eval(expression);
      if (value == null) return null;
      options.add(value);
    }
    return options.isEmpty ? null : Template.oneOf(options);
  }

  Template? _reference(Element? element, Expression e) {
    switch (element) {
      case null:
        return null;
      case FormalParameterElement():
        final owner = element.baseElement.enclosingElement;
        if (owner != null && scope != null && owner.baseElement == scope!.baseElement) {
          return Template([Param(idOf(element), element.name ?? 'p')]);
        }
        return Template.hole(element.name ?? 'p');
      case LocalVariableElement():
        final initializer = locals[element];
        return initializer == null ? Template.hole(element.name ?? 'v') : eval(initializer);
      case PropertyAccessorElement(isOriginVariable: true, :final variable):
        return _variable(variable);
      case PropertyAccessorElement():
        return isWorkspace(element) ? _ref(element, Call(idOf(element), const {})) : null;
      case PropertyInducingElement():
        return _variable(element);
      default:
        return null;
    }
  }

  Template? _variable(PropertyInducingElement variable) {
    final constant = variable.computeConstantValue()?.toStringValue();
    if (constant != null) return Template.text(constant);
    if (isWorkspace(variable)) return _ref(variable, VarRef(idOf(variable)));
    return null;
  }

  /// `uri.path`, `uri.toString()` and the like keep the underlying value.
  Template? _member(Expression? target, String name) {
    if (target == null || !_passThrough.contains(name)) return null;
    return eval(target);
  }

  static const _passThrough = {'path', 'url', 'uri', 'toString'};

  Template? _creation(InstanceCreationExpression e) {
    final ctor = e.constructorName.element;
    if (ctor == null || !_isUri(ctor.enclosingElement)) return null;
    return _uri(ctor.name ?? 'new', e.argumentList);
  }

  Template? _invocation(MethodInvocation e) {
    final callee = e.methodName.element;
    final name = e.methodName.name;
    if (callee is ExecutableElement && _isUri(callee.enclosingElement)) {
      if (callee is MethodElement && !callee.isStatic) {
        return switch (name) {
          'toString' || 'replace' || 'normalizePath' || 'removeFragment' => eval(e.target),
          'resolve' => _concat([eval(e.target), eval(e.argumentList.arguments.firstOrNull?.argumentExpression)]),
          _ => null,
        };
      }
      return _uri(name, e.argumentList);
    }
    if (name == 'toString' && e.argumentList.arguments.isEmpty) return eval(e.target);
    if (callee is ExecutableElement && isWorkspace(callee)) {
      return _ref(callee, Call(idOf(callee), arguments(e.argumentList)));
    }
    return null;
  }

  Template? _uri(String constructor, ArgumentList args) {
    Expression? named(String n) => [
      for (final a in args.arguments)
        if (a is NamedArgument && a.name.lexeme == n) a.argumentExpression,
    ].firstOrNull;
    final positional = [
      for (final a in args.arguments)
        if (a is! NamedArgument) a.argumentExpression,
    ];
    return switch (constructor) {
      'new' || '' => _uriFromParts(named('scheme'), named('host'), named('path')),
      'parse' || 'tryParse' || 'decodeFull' || 'encodeFull' => eval(positional.firstOrNull),
      'https' ||
      'http' => _uriFromParts(null, positional.firstOrNull, positional.elementAtOrNull(1), scheme: constructor),
      _ => null,
    };
  }

  Template? _uriFromParts(Expression? schemeArg, Expression? hostArg, Expression? pathArg, {String? scheme}) {
    final path = pathArg == null ? Template.text('/') : eval(pathArg);
    if (path == null) return null;
    final host = hostArg == null ? null : eval(hostArg);
    if (host == null || !host.isPlainText) return path;
    final schemeText = scheme ?? eval(schemeArg)?.render() ?? 'https';
    return Template.text('$schemeText://${host.render()}/') + path;
  }

  Template _ref(Element element, Part part) {
    onReference?.call(element);
    return Template([part]);
  }

  bool _isUri(Element? type) => type?.name == 'Uri' && type?.library?.uri.toString() == 'dart:core';

  /// Argument templates keyed by the callee's parameter ids.
  Map<String, Template> arguments(ArgumentList args) => {
    for (final a in args.arguments)
      if (a.correspondingParameter case final p?) idOf(p): evalOrHole(a.argumentExpression),
  };
}

/// A readable name for a runtime value: `user.id` gives `id`.
String holeName(Expression e) {
  final match = RegExp(r'([A-Za-z_][A-Za-z0-9_]*)\W*$').firstMatch(e.toSource());
  final name = match?.group(1);
  return name == null || const {'true', 'false', 'null', 'this'}.contains(name) ? 'value' : name;
}
