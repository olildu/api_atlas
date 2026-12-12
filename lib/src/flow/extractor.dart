import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';

import '../clients/clients.dart';
import '../clients/retrofit.dart';
import 'evaluator.dart';
import 'facts.dart';
import 'ids.dart';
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
      _inside(node.declaredFragment?.element, node.body, () => super.visitMethodDeclaration(node));

  @override
  void visitConstructorDeclaration(ConstructorDeclaration node) =>
      _inside(node.declaredFragment?.element, node.body, () => super.visitConstructorDeclaration(node));

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    if (node.parent is! CompilationUnit) return super.visitFunctionDeclaration(node);
    _inside(node.declaredFragment?.element, node.functionExpression.body, () => super.visitFunctionDeclaration(node));
  }

  void _inside(ExecutableElement? element, FunctionBody body, void Function() visit) {
    final outer = _executable;
    _executable = element;
    evaluator.scope = element;
    try {
      if (element != null) {
        _recordBuilder(element, body);
        _recordOverrides(element);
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
    final returned = _returnedExpressions(body);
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
  /// URL its calls use.
  @override
  void visitAssignmentExpression(AssignmentExpression node) {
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
    super.visitMethodInvocation(node);
  }

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    _call(node, node.constructorName.element, node.argumentList);
    super.visitInstanceCreationExpression(node);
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
    if (url == null) return;
    args[urlKey] = client.urlField == null
        ? evaluator.evalOrHole(url)
        : evaluator.field(url, client.urlField!) ?? Template.hole(holeName(url), opaque: true);
    sources[urlKey] = (client.urlField == null ? null : _namedSource(url, client.urlField!)) ?? url.toSource();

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
        (client.urlField == null || client.isGraphql ? null : evaluator.field(url, 'baseUrl')) ??
        evaluator.eval(receiver);
    if ((client.client == 'dio' || client.isGraphql) && base != null && !base.isOpaque) args[baseKey] = base;
  }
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

List<Expression> _returnedExpressions(FunctionBody body) {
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
