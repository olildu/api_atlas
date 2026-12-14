import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';

import '../clients/clients.dart';
import '../clients/graphql_codegen.dart';
import '../clients/graphql_document.dart';
import 'ids.dart';
import 'injection.dart';
import 'template.dart';

/// Evaluates URL expressions in one resolved file into [Template]s.
///
/// Anything defined in another file of the workspace becomes a [VarRef] or
/// [Call] for the solver to fill in, so this never needs another file's AST.
class Evaluator {
  Evaluator({required this.isWorkspace, required this.locals, this.iterated = const {}, this.onReference});

  /// Whether an element is declared in a scanned package.
  final bool Function(Element element) isWorkspace;

  /// Initializers of variables declared in the current file.
  final Map<Element, Expression> locals;

  /// Loop variables and closure parameters, mapped to the collection they
  /// walk through. Each becomes one alternative per element.
  final Map<Element, Expression> iterated;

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
    PrefixedIdentifier() => _member(e.prefix, e.identifier) ?? _reference(e.element, e),
    PropertyAccess() => _member(e.target, e.propertyName) ?? _reference(e.propertyName.element, e),
    InstanceCreationExpression() => _creation(e),
    MethodInvocation() => _invocation(e),
    FunctionExpressionInvocation() => _lookup(e.element, e.typeArgumentTypes, e.argumentList),
    CascadeExpression() => _cascade(e),
    AsExpression(:final expression) => eval(expression),
    PostfixExpression(operator: Token(lexeme: '!'), :final operand) => eval(operand),
    // `_client ??= GraphQLClient(...)` and `client = ...` give the new value.
    AssignmentExpression(operator: Token(lexeme: '=' || '??='), :final rightHandSide) => eval(rightHandSide),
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
    if (iterated[element] case final collection?) return _elements(collection);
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
    // `NetworkRequestType.post`, read later as `.name` for the method.
    if (variable is FieldElement && variable.isEnumConstant && _httpVerbs.contains(variable.name)) {
      return Template.text(variable.name!);
    }
    final value = variable.computeConstantValue();
    final constant = value == null ? null : value.toStringValue() ?? constantDocument(value);
    if (constant != null) return Template.text(constant);
    if (isWorkspace(variable)) return _ref(variable, VarRef(idOf(variable)));
    return null;
  }

  /// `uri.path`, `uri.toString()` and the like keep the underlying value.
  /// `entry.key` on a loop over `map.entries` is each key of the map. A
  /// field of a workspace class, as in `request.path`, is that field instead,
  /// and an enum's `.name` is the enum value.
  Template? _member(Expression? target, SimpleIdentifier member) {
    final name = member.name;
    if (target == null) return null;
    if ((name == 'key' || name == 'value') && target is SimpleIdentifier) {
      if (iterated[target.element] case PrefixedIdentifier(
        :final prefix,
        identifier: SimpleIdentifier(name: 'entries'),
      )) {
        return _elements(prefix, name == 'key' ? _Pick.key : _Pick.value);
      }
    }
    if (name == 'name' && target.staticType?.element is EnumElement) return eval(target);
    if (!_passThrough.contains(name) || (member.element != null && isWorkspace(member.element!))) return null;
    return eval(target);
  }

  /// Every element of a collection literal, reached directly or through a
  /// variable, `.keys`, `.values`, `.toList()` or a wrapping constructor such
  /// as `List.unmodifiable([...])`. Elements we can't follow become holes so
  /// the call is still reported.
  Template? _elements(Expression collection, [_Pick pick = _Pick.key]) {
    if (_depth > 8) return null;
    _depth++;
    try {
      return switch (collection.unParenthesized) {
        PrefixedIdentifier(:final prefix, identifier: SimpleIdentifier(:final name)) when _views.containsKey(name) =>
          _elements(prefix, _views[name]!),
        PropertyAccess(:final target?, propertyName: SimpleIdentifier(:final name)) when _views.containsKey(name) =>
          _elements(target, _views[name]!),
        MethodInvocation(:final target?, methodName: SimpleIdentifier(name: 'toList' || 'toSet' || 'unlock')) =>
          _elements(target, pick),
        ListLiteral(:final elements) || SetOrMapLiteral(:final elements) => _literalElements(elements, pick),
        InstanceCreationExpression(:final argumentList) => switch (argumentList.arguments.firstOrNull) {
          final first? => _elements(first.argumentExpression, pick),
          null => null,
        },
        SimpleIdentifier(:final element) || PrefixedIdentifier(:final element) => switch (_initializerOf(element)) {
          final initializer? => _elements(initializer, pick),
          null => null,
        },
        _ => null,
      };
    } finally {
      _depth--;
    }
  }

  static const _views = {'keys': _Pick.key, 'values': _Pick.value};

  Template? _literalElements(List<CollectionElement> elements, _Pick pick) {
    final values = [
      for (final element in elements)
        switch (element) {
          MapLiteralEntry(:final key, :final value) => evalOrHole(pick == _Pick.value ? value : key),
          Expression() => evalOrHole(element),
          _ => null,
        },
    ].nonNulls;
    return values.isEmpty ? null : Template.oneOf(values);
  }

  Expression? _initializerOf(Element? element) {
    final variable = element is PropertyAccessorElement ? element.variable : element;
    return variable == null ? null : locals[variable];
  }

  static const _passThrough = {'path', 'url', 'uri', 'toString'};

  static const _httpVerbs = {'get', 'post', 'put', 'patch', 'delete', 'head', 'options'};

  Template? _creation(InstanceCreationExpression e) {
    final ctor = e.constructorName.element;
    if (ctor == null) return null;
    if (_isUri(ctor.enclosingElement)) return _uri(ctor.name ?? 'new', e.argumentList);
    if (_isDio(ctor.enclosingElement)) return _dioBaseUrl(e);
    if (_isGraphqlLink(ctor.enclosingElement)) return _graphqlEndpoint(e);
    if (isRiverpodProvider(ctor.enclosingElement)) {
      return switch (e.argumentList.arguments.firstOrNull?.argumentExpression) {
        final FunctionExpression create => result(create),
        _ => null,
      };
    }
    if (_ferryRequest(ctor.enclosingElement) case final document?) return Template.text(document);
    return null;
  }

  /// A ferry request class, `GGetUserReq` in `user.req.gql.dart`, stands for
  /// the document it was generated from.
  String? _ferryRequest(InterfaceElement type) {
    final file = type.library.firstFragment.source.fullName;
    if (!file.endsWith('.req.gql.dart')) return null;
    final name = RegExp(r'^G(\w+)Req$').firstMatch(type.name ?? '')?.group(1);
    return name == null ? null : ferryDocument(file, name);
  }

  /// The `'query'` entry of a request body sent as GraphQL over plain HTTP:
  /// `jsonEncode({'query': document, ...})` or a map given to Dio. Null when
  /// the body has no such entry.
  Template? graphqlQuery(Expression body) {
    Expression resolve(Expression e) => switch (e.unParenthesized) {
      SimpleIdentifier(element: LocalVariableElement() && final local) when locals[local] != null => resolve(
        locals[local]!,
      ),
      MethodInvocation(methodName: SimpleIdentifier(name: 'jsonEncode' || 'encode'), :final argumentList)
          when argumentList.arguments.isNotEmpty =>
        resolve(argumentList.arguments.first.argumentExpression),
      final other => other,
    };
    if (resolve(body) case SetOrMapLiteral(:final elements)) {
      for (final element in elements) {
        if (element case MapLiteralEntry(key: SimpleStringLiteral(value: 'query'), :final value)) {
          return evalOrHole(value);
        }
      }
    }
    return null;
  }

  /// A GraphQL client stands for its endpoint: `GraphQLClient(link: x)` gives
  /// the endpoint of `x`, and `HttpLink('https://api.example.com/graphql')`
  /// gives that URL.
  Template? _graphqlEndpoint(InstanceCreationExpression e) {
    final args = e.argumentList.arguments;
    return switch (e.constructorName.type.name.lexeme) {
      'GraphQLClient' => eval(_named(args, 'link')),
      'HttpLink' => eval(args.where((a) => a is! NamedArgument).firstOrNull?.argumentExpression),
      _ => null,
    };
  }

  bool _isGraphqlLink(Element? type) {
    final library = type?.library?.uri.toString() ?? '';
    return library.startsWith('package:graphql/') || library.startsWith('package:gql_http_link/');
  }

  /// A Dio client stands for its base URL, so calls on it can be prefixed:
  /// `Dio(BaseOptions(baseUrl: x))` and `BaseOptions(baseUrl: x)` give `x`.
  Template? _dioBaseUrl(InstanceCreationExpression e) {
    final args = e.argumentList.arguments;
    final options = switch (e.constructorName.type.name.lexeme) {
      'Dio' => args.where((a) => a is! NamedArgument).firstOrNull?.argumentExpression,
      'BaseOptions' || 'RequestOptions' => _named(args, 'baseUrl'),
      _ => null,
    };
    return eval(options);
  }

  /// `Dio()..options.baseUrl = x` gives `x`; other cascades keep the target.
  Template? _cascade(CascadeExpression e) {
    for (final section in e.cascadeSections) {
      if (section case AssignmentExpression(
        leftHandSide: PropertyAccess(propertyName: SimpleIdentifier(name: 'baseUrl')),
        :final rightHandSide,
      )) {
        return eval(rightHandSide);
      }
    }
    return eval(e.target);
  }

  /// The value of [field] in an options object created inline, such as
  /// `Options(method: 'PUT')`. [absent] is returned when the object is created
  /// without that field; anything other than an inline creation is a hole.
  Template? field(Expression options, String field, {String? absent}) {
    var e = options.unParenthesized;
    // `final options = QueryOptions(...); client.query(options);`
    if (e case SimpleIdentifier(element: LocalVariableElement() && final local)) {
      if (locals[local]?.unParenthesized case final InstanceCreationExpression initializer) e = initializer;
    }
    if (e is! InstanceCreationExpression) return Template.hole(holeName(options), opaque: true);
    // graphql_codegen's `Options$Query$GetUser(...)` sets the document itself.
    if (field == 'document' && e.constructorName.element != null) {
      if (codegenOperation(e.constructorName.element!) case (:final document, sends: false, type: _)) {
        return Template.text(document);
      }
    }
    final value = _named(e.argumentList.arguments, field);
    if (value == null) return absent == null ? null : Template.text(absent);
    return evalOrHole(value);
  }

  Expression? _named(List<Argument> args, String name) => [
    for (final a in args)
      if (a is NamedArgument && a.name.lexeme == name) a.argumentExpression,
  ].firstOrNull;

  bool _isGraphqlFunction(ExecutableElement callee) {
    final library = callee.library.uri.toString();
    return library.startsWith('package:graphql/') ||
        library.startsWith('package:gql/') ||
        library.startsWith('package:gql_link/');
  }

  bool _isDio(Element? type) => type?.library?.uri.toString().startsWith('package:dio/') ?? false;

  /// A client looked up by type, as in `GetIt.I<GraphQLClient>()`,
  /// `locator.get<Dio>(instanceName: 'auth')` or `context.read<GraphQLClient>()`.
  /// It stands for whatever was registered under that type. An instance name
  /// that isn't a constant matches no registration.
  Template? _lookup(Element? callee, List<DartType>? types, ArgumentList args) {
    if (callee is! ExecutableElement || !isLookup(callee)) return null;
    final injector = Injector.of(callee)!;
    final name = switch (_named(args.arguments, 'instanceName')) {
      null => null,
      final e => eval(e),
    };
    if (name != null && !name.isPlainText) return Template.hole('instance', opaque: true);
    final id = injectionId(injector, types?.firstOrNull, name: name?.render());
    return id == null ? null : Template([VarRef(id)]);
  }

  /// Firestore references, Supabase tables and callable functions stand for
  /// their path: `collection('users').doc(id)` is `users/{id}`, and a query
  /// built on a reference keeps its path.
  Template? _sdkPath(MethodInvocation e, ExecutableElement callee) {
    final first = e.argumentList.arguments.where((a) => a is! NamedArgument).firstOrNull?.argumentExpression;
    Template? segment() => first == null ? null : _segment(first);
    Template? under(Template? child) => _concat([eval(e.target), Template.text('/'), child]);
    return switch ((sdkClientOf(callee), callee.enclosingElement?.name, e.methodName.name)) {
      ('firestore', 'FirebaseFirestore', 'collection' || 'doc' || 'collectionGroup') => segment(),
      ('firestore', 'DocumentReference', 'collection') => under(segment()),
      ('firestore', 'CollectionReference', 'doc') => under(first == null ? Template.hole('id') : segment()),
      ('firestore', _, 'where' || 'orderBy' || 'limit' || 'limitToLast' || 'startAt' || 'startAfter') ||
      (
        'firestore',
        _,
        'startAtDocument' || 'startAfterDocument' || 'endAt' || 'endBefore' || 'withConverter',
      ) => eval(e.target),
      ('supabase', _, 'from') => segment(),
      ('functions', 'FirebaseFunctions', 'httpsCallable') => segment(),
      _ => null,
    };
  }

  /// A path segment: its value when it can be followed, else a placeholder
  /// named after it.
  Template _segment(Expression e) {
    final value = eval(e);
    return value != null && !value.isOpaque ? value : Template.hole(holeName(e));
  }

  /// What a closure returns: one alternative per `return`. Null unless every
  /// one can be followed.
  Template? result(FunctionExpression function) => _oneOf(returnedExpressions(function.body));

  Template? _invocation(MethodInvocation e) {
    final callee = e.methodName.element;
    final name = e.methodName.name;
    if (_lookup(callee, e.typeArgumentTypes, e.argumentList) case final value?) return value;
    if (callee is ExecutableElement && sdkClientOf(callee) != null) return _sdkPath(e, callee);
    if (callee is ExecutableElement && isRiverpodRead(callee)) {
      return eval(e.argumentList.arguments.firstOrNull?.argumentExpression);
    }
    if (callee is ExecutableElement && _isUri(callee.enclosingElement)) {
      if (callee is MethodElement && !callee.isStatic) {
        return switch (name) {
          'replace' => _withQuery(eval(e.target), _namedArg(e.argumentList, 'queryParameters')),
          'toString' || 'normalizePath' || 'removeFragment' => eval(e.target),
          'resolve' => _concat([eval(e.target), eval(e.argumentList.arguments.firstOrNull?.argumentExpression)]),
          _ => null,
        };
      }
      return _uri(name, e.argumentList);
    }
    if (name == 'toString' && e.argumentList.arguments.isEmpty) return eval(e.target);
    if ((name == 'replaceFirst' || name == 'replaceAll') && _isString(callee?.enclosingElement)) {
      return _replace(e, all: name == 'replaceAll');
    }
    // `gql(document)` parses a document; we keep the text. `auth.concat(http)`
    // ends in the link that sends the request.
    if (callee is ExecutableElement && _isGraphqlFunction(callee)) {
      return switch (name) {
        'gql' || 'parseString' => eval(e.argumentList.arguments.firstOrNull?.argumentExpression),
        'concat' => eval(e.argumentList.arguments.firstOrNull?.argumentExpression),
        _ => null,
      };
    }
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
      'new' || '' => _withQuery(_uriFromParts(named('scheme'), named('host'), named('path')), named('queryParameters')),
      'parse' || 'tryParse' || 'decodeFull' || 'encodeFull' => eval(positional.firstOrNull),
      'https' || 'http' => _withQuery(
        _uriFromParts(null, positional.firstOrNull, positional.elementAtOrNull(1), scheme: constructor),
        positional.elementAtOrNull(2),
      ),
      _ => null,
    };
  }

  Expression? _namedArg(ArgumentList args, String name) => _named(args.arguments, name);

  /// [url] followed by the names of the query parameters in [parameters],
  /// when that is a map literal with string keys: `?page=&q=`. The values
  /// are left out; only the names are reported.
  Template? _withQuery(Template? url, Expression? parameters) {
    if (url == null || parameters == null) return url;
    final names = queryNames(parameters);
    if (names.isEmpty) return url;
    final separator = url.render().contains('?') ? '&' : '?';
    return url + Template.text('$separator${names.map((n) => '$n=').join('&')}');
  }

  /// The string keys of a map literal, such as Dio's `queryParameters:`.
  List<String> queryNames(Expression parameters) {
    var e = parameters.unParenthesized;
    if (e case SimpleIdentifier(element: LocalVariableElement() && final local) when locals[local] != null) {
      e = locals[local]!.unParenthesized;
    }
    if (e is! SetOrMapLiteral) return const [];
    return [
      for (final element in e.elements)
        if (element case MapLiteralEntry(key: SimpleStringLiteral(:final value))) value,
    ];
  }

  Template? _uriFromParts(Expression? schemeArg, Expression? hostArg, Expression? pathArg, {String? scheme}) {
    final path = pathArg == null ? Template.text('/') : eval(pathArg);
    if (path == null) return null;
    final host = hostArg == null ? null : eval(hostArg);
    // A host that is only a runtime value tells us nothing; one with literal
    // text, as in `'$region.api.example.com'`, still names the backend.
    if (host == null || !host.parts.any((p) => p is Text && p.value.isNotEmpty)) return path;
    final schemeText = scheme ?? eval(schemeArg)?.render() ?? 'https';
    return Template.text('$schemeText://') + host + Template.text('/') + path;
  }

  Template _ref(Element element, Part part) {
    onReference?.call(element);
    return Template([part]);
  }

  /// `'https://{lang}.example.com'.replaceFirst('{lang}', code)` with a
  /// literal pattern found in the text puts `code` in its place.
  Template? _replace(MethodInvocation e, {required bool all}) {
    if (e.argumentList.arguments case [
      SimpleStringLiteral(value: final pattern),
      final Expression replacement,
    ] when pattern.isNotEmpty) {
      final target = eval(e.target);
      return target == null ? null : _replaced(target, pattern, replacement, all: all);
    }
    return null;
  }

  Template? _replaced(Template target, String pattern, Expression replacement, {required bool all}) {
    final value = eval(replacement);
    final inserted = value != null && !value.isOpaque ? value.parts : [Hole(holeName(replacement))];
    var replaced = false;
    final parts = <Part>[];
    for (final part in target.compact.parts) {
      if (part is! Text || (replaced && !all)) {
        parts.add(part);
        continue;
      }
      var rest = part.value;
      for (var at = rest.indexOf(pattern); at >= 0 && (all || !replaced); at = rest.indexOf(pattern)) {
        parts
          ..add(Text(rest.substring(0, at)))
          ..addAll(inserted);
        rest = rest.substring(at + pattern.length);
        replaced = true;
      }
      parts.add(Text(rest));
    }
    return replaced ? Template(parts) : null;
  }

  bool _isString(Element? type) => type?.name == 'String' && type?.library?.uri.toString() == 'dart:core';

  bool _isUri(Element? type) => type?.name == 'Uri' && type?.library?.uri.toString() == 'dart:core';

  /// Argument templates keyed by the callee's parameter ids.
  Map<String, Template> arguments(ArgumentList args) => {
    for (final a in args.arguments)
      if (a.correspondingParameter case final p?) idOf(p): evalOrHole(a.argumentExpression),
  };
}

enum _Pick { key, value }

/// A readable name for a runtime value: `user.id` gives `id`.
String holeName(Expression e) {
  final match = RegExp(r'([A-Za-z_][A-Za-z0-9_]*)\W*$').firstMatch(e.toSource());
  final name = match?.group(1);
  return name == null || const {'true', 'false', 'null', 'this'}.contains(name) ? 'value' : name;
}

/// The expressions a function body returns, leaving out nested closures.
List<Expression> returnedExpressions(FunctionBody body) {
  if (body is ExpressionFunctionBody) return [body.expression];
  if (body is! BlockFunctionBody) return const [];
  final returns = <ReturnStatement>[];
  body.block.accept(_ReturnCollector(returns));
  return [for (final r in returns) ?r.expression];
}

class _ReturnCollector extends RecursiveAstVisitor<void> {
  _ReturnCollector(this.returns);

  final List<ReturnStatement> returns;

  @override
  void visitReturnStatement(ReturnStatement node) => returns.add(node);

  @override
  void visitFunctionExpression(FunctionExpression node) {}
}
