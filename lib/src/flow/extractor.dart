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
  final locals = <Element, Expression>{};
  unit.unit.accept(_LocalCollector(locals));
  final facts = FileFacts();
  final evaluator = Evaluator(
    isWorkspace: isWorkspace,
    locals: locals,
    onReference: (element) {
      if (declaringFile(element) case final file?) facts.references.add(file);
    },
  );
  unit.unit.accept(_Extractor(unit, facts, evaluator, isWorkspace));
  collectRetrofit(unit, facts);
  return facts;
}

class _LocalCollector extends RecursiveAstVisitor<void> {
  _LocalCollector(this.locals);

  final Map<Element, Expression> locals;

  @override
  void visitVariableDeclaration(VariableDeclaration node) {
    final element = node.declaredFragment?.element;
    final initializer = node.initializer;
    if (element is LocalVariableElement && initializer != null) locals[element] = initializer;
    super.visitVariableDeclaration(node);
  }
}

class _Extractor extends RecursiveAstVisitor<void> {
  _Extractor(this.unit, this.facts, this.evaluator, this.isWorkspace);

  final ResolvedUnitResult unit;
  final FileFacts facts;
  final Evaluator evaluator;
  final bool Function(Element) isWorkspace;

  ExecutableElement? _executable;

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
      if (element != null) _recordBuilder(element, body);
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

  @override
  void visitVariableDeclaration(VariableDeclaration node) {
    final element = node.declaredFragment?.element;
    final initializer = node.initializer;
    if (element is PropertyInducingElement && initializer != null && _executable == null) {
      final value = evaluator.eval(initializer);
      if (value != null && !value.isOpaque) facts.variables[idOf(element)] = value;
    }
    super.visitVariableDeclaration(node);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    _call(node, node.methodName.element, node.argumentList);
    super.visitMethodInvocation(node);
  }

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    _call(node, node.constructorName.element, node.argumentList);
    super.visitInstanceCreationExpression(node);
  }

  void _call(AstNode node, Element? element, ArgumentList arguments) {
    if (element is! ExecutableElement || arguments.arguments.isEmpty) return;
    final client = clientCallFor(element);
    final inWorkspace = isWorkspace(element);
    if (client == null && !inWorkspace) return;

    final args = <String, Template>{};
    final sources = <String, String>{};
    for (final argument in arguments.arguments) {
      final parameter = argument.correspondingParameter;
      if (parameter == null) continue;
      final id = idOf(parameter);
      args[id] = evaluator.evalOrHole(argument.argumentExpression);
      sources[id] = argument.argumentExpression.toSource();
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
    );
    if (client != null) {
      String? param(String? name) => [
        for (final p in element.formalParameters)
          if (p.name == name) idOf(p),
      ].firstOrNull;
      site
        ..urlParamId = param(client.urlParam)
        ..methodParamId = param(client.methodParam);
    }
    facts.calls.add(site);
  }
}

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
