import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';

import '../clients/chopper.dart';
import '../clients/clients.dart';
import '../clients/retrofit.dart';
import 'evaluator.dart';
import 'facts.dart';
import 'ids.dart';
import 'injection.dart';
import 'template.dart';

/// Reduces a resolved file to [FileFacts]. The AST can be dropped afterwards.
FileFacts extractFacts(ResolvedUnitResult unit, {required bool Function(Element) isWorkspace}) {
  final collector = _LocalCollector();
  unit.unit.accept(collector);
  final facts = FileFacts();
  final evaluator = Evaluator(
    isWorkspace: isWorkspace,
    locals: collector.locals,
    iterated: collector.iterated,
    onReference: (element) {
      if (declaringFile(element) case final file?) facts.references.add(file);
    },
  );
  unit.unit.accept(_Extractor(unit, facts, evaluator, isWorkspace));
  collectRetrofit(unit, facts);
  collectChopper(unit, facts);
  return facts;
}

class _LocalCollector extends RecursiveAstVisitor<void> {
  /// Initializers of local variables, and of top-level variables and fields
  /// declared in this file.
  final locals = <Element, Expression>{};

  /// Loop variables and closure parameters, mapped to the collection they
  /// walk through.
  final iterated = <Element, Expression>{};

  static const _elementCallbacks = {'map', 'forEach', 'expand', 'where', 'any', 'every', 'firstWhere', 'lastWhere'};

  @override
  void visitVariableDeclaration(VariableDeclaration node) {
    final element = node.declaredFragment?.element;
    final initializer = node.initializer;
    if (element != null && initializer != null) locals[element] = initializer;
    super.visitVariableDeclaration(node);
  }

  @override
  void visitForEachPartsWithDeclaration(ForEachPartsWithDeclaration node) {
    if (node.loopVariable.declaredFragment?.element case final variable?) iterated[variable] = node.iterable;
    super.visitForEachPartsWithDeclaration(node);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final target = node.target;
    final callback = node.argumentList.arguments.firstOrNull?.argumentExpression;
    if (target != null && _elementCallbacks.contains(node.methodName.name) && callback is FunctionExpression) {
      final parameter = callback.parameters?.parameters.firstOrNull?.declaredFragment?.element;
      if (parameter != null) iterated[parameter] = target;
    }
    super.visitMethodInvocation(node);
  }
}

class _Extractor extends RecursiveAstVisitor<void> {
  _Extractor(this.unit, this.facts, this.evaluator, this.isWorkspace);

  final ResolvedUnitResult unit;
  final FileFacts facts;
  final Evaluator evaluator;
  final bool Function(Element) isWorkspace;

  ExecutableElement? _executable;

  /// A trailing `// api_atlas: ignore` covers its own line; one on a line of
  /// its own covers the next line, as with the analyzer's `// ignore:`.
  late final Set<int> _ignoredLines = {
    for (final (index, line) in unit.content.split('\n').indexed)
      if (line.contains('// api_atlas: ignore')) line.trimLeft().startsWith('//') ? index + 2 : index + 1,
  };

  @override
  void visitMethodDeclaration(MethodDeclaration node) =>
      _inside(node.declaredFragment, node.body, () => super.visitMethodDeclaration(node));

  @override
  void visitConstructorDeclaration(ConstructorDeclaration node) =>
      _inside(node.declaredFragment, node.body, () => super.visitConstructorDeclaration(node));

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    if (node.parent is! CompilationUnit) return super.visitFunctionDeclaration(node);
    _inside(node.declaredFragment, node.functionExpression.body, () => super.visitFunctionDeclaration(node));
  }

  void _inside(ExecutableFragment? fragment, FunctionBody body, void Function() visit) {
    final element = fragment?.element;
    final outer = _executable;
    _executable = element;
    evaluator.scope = element;
    try {
      if (fragment != null && element != null) {
        _recordBuilder(element, body);
        _recordOverrides(element);
        _recordMember(element);
        _recordDeclaration(element, fragment);
      }
      visit();
    } finally {
      _executable = outer;
      evaluator.scope = outer;
    }
  }

  /// Records functions and getters whose every `return` builds a value we can
  /// follow, such as `Uri apiUri(String path) => Uri.https(host, path)`.
  void _recordBuilder(ExecutableElement element, FunctionBody body) {
    final returned = returnedExpressions(body);
    if (returned.isEmpty) return;
    final options = <Template>[];
    for (final expression in returned) {
      final value = evaluator.eval(expression);
      if (value == null || value.isOpaque) return;
      options.add(value);
    }
    facts.builders[idOf(element)] = Template.oneOf(options);
  }

  void _recordOverrides(Element element) {
    final name = element.name;
    final owner = element.enclosingElement;
    if (name == null || owner is! InterfaceElement) return;
    final getter = element is PropertyAccessorElement || element is FieldElement;
    for (final supertype in owner.allSupertypes) {
      final overridden = getter ? supertype.getGetter(name) : supertype.getMethod(name);
      if (overridden == null) continue;
      if (isWorkspace(overridden)) facts.overrides.putIfAbsent(idOf(overridden), () => {}).add(idOf(element));
      if (clientCallFor(overridden) != null) facts.clientOverrides.add(idOf(element));
    }
  }

  /// Notes where [element]'s name is written: the class name for a
  /// constructor, as in `Order.fromJson`.
  void _recordDeclaration(ExecutableElement element, ExecutableFragment fragment) {
    final offset = switch (fragment) {
      ConstructorFragment(:final typeNameOffset?) => typeNameOffset,
      _ => fragment.nameOffset ?? fragment.offset,
    };
    final location = unit.lineInfo.getLocation(offset);
    facts.declarations[idOf(element)] = MemberLocation(
      file: unit.path,
      line: location.lineNumber,
      column: location.columnNumber,
    );
  }

  /// Notes which class [element] belongs to, and what kind of class that is.
  void _recordMember(ExecutableElement element) {
    final owner = element.enclosingElement;
    if (owner is! InterfaceElement) return;
    final id = _recordClass(owner);
    if (id != null) facts.members[idOf(element)] = id;
  }

  String? _recordClass(InterfaceElement element) {
    final fragment = element.firstFragment;
    if (fragment.libraryFragment.source.fullName != unit.path) return null;
    final id = idOf(element);
    if (facts.classes.containsKey(id)) return id;
    final kind = classKind(element);
    facts.classes[id] = ClassFacts(
      name: element.name ?? '?',
      kind: kind.kind,
      widget: kind.widget,
      file: unit.path,
      line: unit.lineInfo.getLocation(fragment.nameOffset ?? fragment.offset).lineNumber,
    );
    return id;
  }

  /// `BlocBuilder<OrdersBloc, OrdersState>`, `context.read<OrdersBloc>()` and
  /// a field of type `OrdersBloc` all tie the class they're in to that Bloc.
  /// Creating one, or `BlocProvider<OrdersBloc>`, doesn't: an app's root
  /// widget provides every Bloc but sends none of their events.
  @override
  void visitNamedType(NamedType node) {
    final type = node.element;
    if (type is InterfaceElement &&
        !_providesOnly(node) &&
        classKind(type).kind == ClassKind.bloc &&
        isWorkspace(type)) {
      final owner = _enclosingClass(node);
      if (owner != null && owner != type) {
        final id = _recordClass(owner);
        if (id != null) facts.blocMentions.putIfAbsent(idOf(type), () => {}).add(id);
      }
    }
    super.visitNamedType(node);
  }

  /// `onPressed: _save` and `on<Load>(_onLoad)` pass a method on without
  /// calling it. Kept apart from [CallSite]s, which the solver reads as calls.
  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    final element = node.element;
    final caller = _executable;
    if (caller != null &&
        (element is MethodElement || element is TopLevelFunctionElement) &&
        !_isInvoked(node) &&
        isWorkspace(element!)) {
      facts.tearOffs.add(TearOff(caller: idOf(caller), callee: idOf(element)));
    }
    super.visitSimpleIdentifier(node);
  }

  @override
  void visitVariableDeclaration(VariableDeclaration node) {
    final element = node.declaredFragment?.element;
    final initializer = node.initializer;
    if (element is FieldElement && !element.isStatic) _recordOverrides(element);
    if (element is PropertyInducingElement && initializer != null && _executable == null) {
      final value = evaluator.eval(initializer);
      if (value != null && !value.isOpaque) facts.variables[idOf(element)] = value;
    }
    super.visitVariableDeclaration(node);
  }

  /// `ApiClient() : _dio = Dio(BaseOptions(baseUrl: ...))`. With several
  /// constructors, each value is kept as an alternative.
  @override
  void visitConstructorFieldInitializer(ConstructorFieldInitializer node) {
    final field = node.fieldName.element;
    final value = evaluator.eval(node.expression);
    if (field is PropertyInducingElement && value != null && !value.isOpaque) {
      final id = idOf(field);
      final existing = facts.variables[id];
      facts.variables[id] = existing == null ? value : Template.oneOf([existing, value]);
    }
    super.visitConstructorFieldInitializer(node);
  }

  /// `Request({required this.url})`: the field holds the constructor's
  /// parameter, as with an initializer list.
  @override
  void visitFieldFormalParameter(FieldFormalParameter node) {
    final parameter = node.declaredFragment?.element;
    if (_executable is ConstructorElement && parameter is FieldFormalParameterElement) {
      if (parameter.field case final field?) {
        final value = Template([Param(idOf(parameter), parameter.name ?? 'p')]);
        final id = idOf(field);
        final existing = facts.variables[id];
        facts.variables[id] = existing == null ? value : Template.oneOf([existing, value]);
      }
    }
    super.visitFieldFormalParameter(node);
  }

  /// `dio.options.baseUrl = ...` on a field or top-level variable sets the base
  /// URL its calls use. `client = GraphQLClient(...)` on a client variable
  /// adds one more value it may hold.
  @override
  void visitAssignmentExpression(AssignmentExpression node) {
    final written = node.writeElement;
    final assigned = written is PropertyAccessorElement ? written.variable : written;
    if (assigned is PropertyInducingElement && isClientType(assigned.type)) {
      final value = evaluator.eval(node.rightHandSide);
      facts.assignments
          .putIfAbsent(idOf(assigned), () => [])
          .add(value ?? Template.hole(holeName(node.rightHandSide), opaque: true));
    }
    final left = node.leftHandSide;
    if (left is PropertyAccess && left.propertyName.name == 'baseUrl') {
      final options = left.target;
      final owner = switch (options) {
        PrefixedIdentifier(:final prefix, identifier: SimpleIdentifier(name: 'options')) => prefix.element,
        PropertyAccess(:final target, propertyName: SimpleIdentifier(name: 'options')) => switch (target) {
          SimpleIdentifier(:final element) => element,
          _ => null,
        },
        _ => null,
      };
      final variable = owner is PropertyAccessorElement ? owner.variable : owner;
      final value = evaluator.eval(node.rightHandSide);
      if (variable is PropertyInducingElement && value != null && !value.isOpaque) {
        facts.variables[idOf(variable)] = value;
      }
    }
    super.visitAssignmentExpression(node);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    _call(node, node.methodName.element, node.argumentList, receiver: node.target);
    if (node.methodName.element case final ExecutableElement method when isGetItRegistration(method)) {
      final id = _injectionId(Injector.getIt, node.typeArgumentTypes?.firstOrNull, node.argumentList);
      final value = node.argumentList.arguments.where((a) => a is! NamedArgument).firstOrNull;
      if (id != null && value != null) _register(id, value.argumentExpression);
    }
    super.visitMethodInvocation(node);
  }

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    _call(node, node.constructorName.element, node.argumentList);
    // `Provider<GraphQLClient>(create: (_) => ...)` and `Provider.value(value: ...)`.
    final type = node.staticType;
    if (type is InterfaceType && Injector.of(type.element) == Injector.provider) {
      final id = _injectionId(Injector.provider, type.typeArguments.firstOrNull, node.argumentList);
      final value = node.argumentList.arguments
          .whereType<NamedArgument>()
          .where((a) => a.name.lexeme == 'create' || a.name.lexeme == 'value')
          .firstOrNull;
      if (id != null && value != null) _register(id, value.argumentExpression);
    }
    if (chopperClient(node) case (:final baseUrl, :final services)) {
      final value = baseUrl == null ? Template.text('') : evaluator.evalOrHole(baseUrl);
      for (final service in services) {
        facts.injections.putIfAbsent(service, () => []).add(value);
      }
    }
    super.visitInstanceCreationExpression(node);
  }

  String? _injectionId(Injector injector, DartType? type, ArgumentList arguments) {
    final name = [
      for (final a in arguments.arguments)
        if (a is NamedArgument && a.name.lexeme == 'instanceName') evaluator.eval(a.argumentExpression),
    ];
    if (name.isEmpty) return injectionId(injector, type);
    // A name only known at runtime can't be matched to a lookup.
    if (name.single case final n? when n.isPlainText) return injectionId(injector, type, name: n.render());
    return null;
  }

  /// Records a registration: a value, a function that builds one, or a
  /// workspace function passed by name.
  void _register(String id, Expression value) {
    final e = value.unParenthesized;
    final template = switch (e) {
      FunctionExpression() => evaluator.result(e),
      Identifier(element: final ExecutableElement function) when isWorkspace(function) => Template([
        Call(idOf(function), const {}),
      ]),
      _ => evaluator.eval(e),
    };
    facts.injections.putIfAbsent(id, () => []).add(template ?? Template.hole(holeName(e), opaque: true));
  }

  void _call(AstNode node, Element? element, ArgumentList arguments, {Expression? receiver}) {
    if (element is! ExecutableElement) return;
    final client = clientCallFor(element);
    final inWorkspace = isWorkspace(element);
    if (client == null && !inWorkspace) return;

    final args = <String, Template>{};
    final sources = <String, String>{};
    if (client != null) {
      _clientArgs(client, arguments, receiver, args, sources);
    } else {
      for (final argument in arguments.arguments) {
        final parameter = argument.correspondingParameter;
        if (parameter == null) continue;
        final id = idOf(parameter);
        args[id] = evaluator.evalOrHole(argument.argumentExpression);
        sources[id] = argument.argumentExpression.toSource();
      }
    }
    if (inWorkspace) {
      if (declaringFile(element) case final file?) facts.references.add(file);
    }

    final location = unit.lineInfo.getLocation(node.offset);
    final site = CallSite(
      callee: idOf(element),
      calleeName: qualifiedName(element),
      caller: _executable == null ? null : idOf(_executable!),
      callerName: _executable == null ? null : qualifiedName(_executable!),
      args: args,
      sources: sources,
      file: unit.path,
      line: location.lineNumber,
      column: location.columnNumber,
      client: client,
      ignored: _ignoredLines.contains(location.lineNumber),
      inClosure: _inClosure(node),
      inLoop: _inLoop(node),
      returned: _isReturned(node),
      enclosingClass: switch (_executable == null ? _enclosingClass(node) : null) {
        final owner? => _recordClass(owner),
        null => null,
      },
    );
    facts.calls.add(site);
  }

  void _clientArgs(
    ClientCall client,
    ArgumentList arguments,
    Expression? receiver,
    Map<String, Template> args,
    Map<String, String> sources,
  ) {
    Expression? argument(String? name) => [
      for (final a in arguments.arguments)
        if (name != null && a.correspondingParameter?.name == name) a.argumentExpression,
    ].firstOrNull;

    final url = argument(client.urlParam);
    if (client.document case final document?) {
      args[urlKey] = Template.text(document);
    } else if (client.urlFromReceiver) {
      args[urlKey] = evaluator.eval(receiver) ?? Template.hole('path', opaque: true);
      sources[urlKey] = receiver?.toSource() ?? '';
    } else {
      if (url == null) return;
      args[urlKey] = client.urlField == null
          ? evaluator.evalOrHole(url)
          : evaluator.field(url, client.urlField!) ?? Template.hole(holeName(url), opaque: true);
      sources[urlKey] = (client.urlField == null ? null : _namedSource(url, client.urlField!)) ?? url.toSource();
      // `dio.get(path, queryParameters: {'page': page})`: the names are kept so
      // a key or token sent in the URL can be found.
      final parameters = client.client == 'dio' ? argument('queryParameters') : null;
      if (parameters != null) {
        final names = evaluator.queryNames(parameters);
        if (names.isNotEmpty) {
          final separator = args[urlKey]!.render().contains('?') ? '&' : '?';
          args[urlKey] = args[urlKey]! + Template.text('$separator${names.map((n) => '$n=').join('&')}');
        }
      }
    }

    final method = argument(client.methodParam);
    final methodValue = switch ((method, client.methodField)) {
      (null, _) => null,
      (final m?, null) => evaluator.evalOrHole(m),
      (final m?, final field?) => evaluator.field(m, field, absent: client.defaultMethod),
    };
    if (methodValue != null) args[methodKey] = methodValue;

    // GraphQL sent as a plain POST: `body: jsonEncode({'query': ...})`.
    final bodyParam = switch (client.client) {
      'http' => 'body',
      'dio' => 'data',
      _ => null,
    };
    if (argument(bodyParam) case final body?) {
      if (evaluator.graphqlQuery(body) case final query?) {
        args[graphqlKey] = query;
        sources[graphqlKey] = body.toSource();
      }
    }

    final base =
        (url == null || client.urlField == null || client.isGraphql ? null : evaluator.field(url, 'baseUrl')) ??
        evaluator.eval(receiver);
    if ((client.client == 'dio' || client.isGraphql) && base != null && !base.isOpaque) args[baseKey] = base;
  }
}

/// Iteration methods whose callback runs once per element.
const _iterationCallbacks = {
  'forEach',
  'map',
  'expand',
  'where',
  'any',
  'every',
  'fold',
  'reduce',
  'firstWhere',
  'lastWhere',
  'singleWhere',
  'takeWhile',
  'skipWhile',
  'removeWhere',
  'retainWhere',
  'asyncMap',
  'asyncExpand',
  'generate',
};

/// Whether [node] is in a closure inside the member being visited.
bool _inClosure(AstNode node) {
  for (AstNode? n = node.parent; n != null && !_isMemberBoundary(n); n = n.parent) {
    if (n is FunctionExpression) return true;
  }
  return false;
}

/// Whether [node] is the value the member being visited returns:
/// `return f();` or `=> f()`, outside any closure.
bool _isReturned(AstNode node) {
  var child = node;
  var parent = node.parent;
  while (parent is ParenthesizedExpression || parent is AwaitExpression) {
    child = parent!;
    parent = child.parent;
  }
  final returned = switch (parent) {
    ReturnStatement(:final expression) => expression == child,
    ExpressionFunctionBody(:final expression) => expression == child,
    _ => false,
  };
  return returned && !_inClosure(node);
}

/// Whether [node] runs once per element of a collection: it is in the body
/// of a `for (x in xs)` loop or collection `for`, or in a callback given to
/// `forEach`, `map` and the like. Counted `for` loops, `while` and `do` are
/// left out: they are mostly retries, polling, paging and batching. A plain
/// closure in between, such as an `onPressed`, stops the search: it runs when
/// tapped, not per element.
bool _inLoop(AstNode node) {
  AstNode child = node;
  for (AstNode? n = node.parent; n != null && !_isMemberBoundary(n); child = n, n = n.parent) {
    switch (n) {
      case ForStatement(forLoopParts: ForEachParts(), :final body) when body == child:
        return true;
      case ForElement(forLoopParts: ForEachParts(), :final body) when body == child:
        return true;
      case FunctionExpression():
        return _isIterationCallback(n);
    }
  }
  return false;
}

bool _isIterationCallback(FunctionExpression closure) {
  var argument = closure.parent;
  if (argument is NamedArgument) argument = argument.parent;
  final call = argument is ArgumentList ? argument.parent : null;
  return switch (call) {
    MethodInvocation(:final methodName) => _iterationCallbacks.contains(methodName.name),
    InstanceCreationExpression(:final constructorName) => _iterationCallbacks.contains(constructorName.name?.name),
    _ => false,
  };
}

/// A member or top-level declaration. A local function is not one: calls in
/// it are counted as in a closure of the member around it.
bool _isMemberBoundary(AstNode node) =>
    node is ClassMember || (node is CompilationUnitMember && node.parent is CompilationUnit);

/// Whether [type] is the class being created, as in `OrdersBloc()`, or a
/// type argument of a provider, as in `BlocProvider<OrdersBloc>`.
bool _providesOnly(NamedType type) {
  if (type.parent is ConstructorName) return true;
  return switch (type.parent?.parent) {
    NamedType(:final name) => name.lexeme.endsWith('Provider'),
    _ => false,
  };
}

/// Whether [node] names the function being called, as in `foo()` or `a.foo()`,
/// rather than passing it on.
bool _isInvoked(SimpleIdentifier node) => switch (node.parent) {
  MethodInvocation(:final methodName) => methodName == node,
  _ => false,
};

InterfaceElement? _enclosingClass(AstNode node) {
  for (AstNode? n = node; n != null; n = n.parent) {
    if (n is ClassDeclaration) return n.declaredFragment?.element;
    if (n is MixinDeclaration) return n.declaredFragment?.element;
  }
  return null;
}

/// Flutter's framework library, `package:flutter/src/widgets/framework.dart`,
/// declares `Widget` and `State`; Bloc's declares `BlocBase`.
({ClassKind kind, String? widget}) classKind(InterfaceElement element) {
  var kind = ClassKind.other;
  String? widget;
  for (final type in [element.thisType, ...element.allSupertypes]) {
    final library = type.element.library.uri.toString();
    switch (type.element.name) {
      case 'Widget' when library.startsWith('package:flutter/'):
        return (kind: ClassKind.widget, widget: null);
      case 'State' when library.startsWith('package:flutter/'):
        kind = ClassKind.state;
        final argument = type.typeArguments.firstOrNull;
        if (argument is InterfaceType && argument.element.name != 'StatefulWidget') widget = argument.element.name;
      case 'BlocBase' when library.startsWith('package:bloc/'):
        if (kind == ClassKind.other) kind = ClassKind.bloc;
    }
  }
  return (kind: kind, widget: widget);
}

/// Source of a named argument in an inline creation, such as `document:` in
/// `QueryOptions(document: gql(text))`.
String? _namedSource(Expression creation, String name) => switch (creation.unParenthesized) {
  InstanceCreationExpression(:final argumentList) => [
    for (final a in argumentList.arguments)
      if (a is NamedArgument && a.name.lexeme == name) a.argumentExpression.toSource(),
  ].firstOrNull,
  _ => null,
};
