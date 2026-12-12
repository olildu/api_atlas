// Feasibility spike: find every REST endpoint in a Flutter app by following
// URL values through wrappers and URI builders, then trace callers up to widgets.
//
// usage: dart run bin/spike.dart <app root> [endpoint-substring-to-trace ...]
import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';

// ---------- value model ----------

sealed class Part {}

class Lit extends Part {
  final String s;
  Lit(this.s);
}

class Hole extends Part {
  final String name;
  Hole(this.name);
}

class ParamRef extends Part {
  final Element p;
  ParamRef(this.p);
}

typedef Tpl = List<Part>;

String show(Tpl? t) {
  if (t == null) return '<unknown>';
  return t.map((p) => switch (p) {
        Lit(:final s) => s,
        Hole(:final name) => '{$name}',
        ParamRef(:final p) => '<${p.name}>',
      }).join();
}

bool hasParamRef(Tpl? t) => t != null && t.any((p) => p is ParamRef);
bool shapesUrl(Tpl? t) => t != null && t.isNotEmpty && t.first is ParamRef;
Tpl? holeify(Tpl? t) => t?.map((p) => p is ParamRef ? Hole(p.p.name ?? 'x') : p).toList();

Tpl? subst(Tpl? t, Map<Element, Tpl?> env) {
  if (t == null) return null;
  final out = <Part>[];
  for (final p in t) {
    if (p is ParamRef) {
      if (!env.containsKey(p.p)) return null;
      final v = env[p.p];
      if (v == null) return null;
      out.addAll(v);
    } else {
      out.add(p);
    }
  }
  return out;
}

// ---------- sinks ----------

class Sink {
  final Tpl url; // may contain ParamRef to this sink's own params
  final Tpl? method; // null = unknown
  final String via;
  Sink(this.url, this.method, this.via);
}

String libOf(Element e) => e.library?.uri.toString() ?? '';

Element base(Element e) => e.baseElement;

/// Built-in client APIs: returns (urlParamName, methodParamName or fixed method).
({String url, String? methodParam, String? fixed})? builtinSink(ExecutableElement e) {
  final lib = libOf(e);
  final owner = e.enclosingElement?.name ?? '';
  final n = e.name ?? '';
  const verbs = {'get', 'post', 'put', 'patch', 'delete', 'head', 'read', 'readBytes'};
  if (lib.startsWith('package:http/')) {
    if (e is ConstructorElement && owner == 'Request') return (url: 'url', methodParam: 'method', fixed: null);
    if (e is ConstructorElement && owner == 'StreamedRequest') return (url: 'url', methodParam: 'method', fixed: null);
    if (verbs.contains(n)) {
      final m = n == 'read' || n == 'readBytes' ? 'GET' : n.toUpperCase();
      return (url: 'url', methodParam: null, fixed: m);
    }
  }
  if (e is ConstructorElement) {
    final cls = e.enclosingElement;
    final isReq = cls.allSupertypes.any((t) => t.element.name == 'BaseRequest' && libOf(t.element).startsWith('package:http/'));
    final ps = e.formalParameters.map((p) => p.name).toSet();
    if (isReq && ps.contains('url') && ps.contains('method')) return (url: 'url', methodParam: 'method', fixed: null);
  }
  if (lib.startsWith('dart:io') || lib.startsWith('dart:_http')) {
    if (owner == 'HttpClient') {
      if (const {'get', 'post', 'put', 'patch', 'delete', 'head'}.contains(n)) {
        return (url: 'path', methodParam: null, fixed: n.toUpperCase());
      }
      if (n.endsWith('Url') && n != 'openUrl') {
        return (url: 'url', methodParam: null, fixed: n.substring(0, n.length - 3).toUpperCase());
      }
      if (n == 'open') return (url: 'path', methodParam: 'method', fixed: null);
      if (n == 'openUrl') return (url: 'url', methodParam: 'method', fixed: null);
    }
  }
  if (lib.startsWith('package:dio/')) {
    if (const {'get', 'post', 'put', 'patch', 'delete', 'head'}.contains(n)) {
      return (url: 'path', methodParam: null, fixed: n.toUpperCase());
    }
    if (n.endsWith('Uri') && n != 'requestUri') {
      return (url: 'uri', methodParam: null, fixed: n.substring(0, n.length - 3).toUpperCase());
    }
  }
  return null;
}

// ---------- index ----------

class Decl {
  final ExecutableElement el;
  final AstNode node; // declaration
  final FunctionBody? body;
  final String file;
  Decl(this.el, this.node, this.body, this.file);
}

final decls = <Element, Decl>{}; // base executable -> decl
final varInits = <Element, Expression>{}; // local/top-level/field variable -> initializer
final derived = <Element, Sink>{}; // base executable -> sink summary
final units = <ResolvedUnitResult>[];

class Indexer extends RecursiveAstVisitor<void> {
  final ResolvedUnitResult unit;
  Indexer(this.unit);

  void _exec(ExecutableElement? e, AstNode n, FunctionBody? b) {
    if (e != null) decls[base(e)] = Decl(e, n, b, unit.path);
  }

  @override
  void visitMethodDeclaration(MethodDeclaration node) {
    _exec(node.declaredFragment?.element, node, node.body);
    super.visitMethodDeclaration(node);
  }

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    _exec(node.declaredFragment?.element, node, node.functionExpression.body);
    super.visitFunctionDeclaration(node);
  }

  @override
  void visitConstructorDeclaration(ConstructorDeclaration node) {
    _exec(node.declaredFragment?.element, node, node.body);
    super.visitConstructorDeclaration(node);
  }

  @override
  void visitVariableDeclaration(VariableDeclaration node) {
    final e = node.declaredFragment?.element;
    final init = node.initializer;
    if (e != null && init != null) varInits[base(e)] = init;
    super.visitVariableDeclaration(node);
  }
}

// ---------- evaluation ----------

Element? paramOwnerOf(Element p) => p.enclosingElement;

Tpl? eval(Expression? x, {int depth = 0}) {
  if (x == null || depth > 6) return null;
  x = x.unParenthesized;
  if (x is SimpleStringLiteral) return [Lit(x.value)];
  if (x is AdjacentStrings) {
    final out = <Part>[];
    for (final s in x.strings) {
      final v = eval(s, depth: depth + 1);
      if (v == null) return null;
      out.addAll(v);
    }
    return out;
  }
  if (x is StringInterpolation) {
    final out = <Part>[];
    for (final el in x.elements) {
      if (el is InterpolationString) {
        out.add(Lit(el.value));
      } else if (el is InterpolationExpression) {
        final v = eval(el.expression, depth: depth + 1);
        if (v != null && (v.every((p) => p is Lit) || hasParamRef(v))) {
          out.addAll(v);
        } else {
          out.add(Hole(holeName(el.expression)));
        }
      }
    }
    return out;
  }
  if (x is BinaryExpression && x.operator.lexeme == '+') {
    final a = eval(x.leftOperand, depth: depth + 1), b = eval(x.rightOperand, depth: depth + 1);
    if (a == null || b == null) return null;
    return [...a, ...b];
  }
  if (x is BinaryExpression && x.operator.lexeme == '??') return eval(x.leftOperand, depth: depth + 1);
  if (x is ConditionalExpression) {
    final a = eval(x.thenExpression, depth: depth + 1), b = eval(x.elseExpression, depth: depth + 1);
    if (hasParamRef(a)) return a;
    if (hasParamRef(b)) return b;
    return a ?? b;
  }
  // uri.path / uri.toString() style accessors keep the underlying value
  if (x is PrefixedIdentifier && const {'path', 'uri', 'url'}.contains(x.identifier.name)) {
    final v = eval(x.prefix, depth: depth + 1);
    if (v != null) return v;
  }
  if (x is PropertyAccess && const {'path', 'uri', 'url'}.contains(x.propertyName.name)) {
    final v = eval(x.target, depth: depth + 1);
    if (v != null) return v;
  }
  if (x is SimpleIdentifier || x is PrefixedIdentifier || x is PropertyAccess) {
    final el = switch (x) {
      SimpleIdentifier() => x.element,
      PrefixedIdentifier() => x.element,
      PropertyAccess() => x.propertyName.element,
      _ => null,
    };
    if (el == null) return null;
    if (el is FormalParameterElement) return [ParamRef(base(el))];
    Element v = el;
    if (el is PropertyAccessorElement) v = el.variable;
    final init = varInits[base(v)];
    if (init != null) return eval(init, depth: depth + 1);
    if (v is VariableElement) {
      final c = v.computeConstantValue()?.toStringValue();
      if (c != null) return [Lit(c)];
    }
    return null;
  }
  if (x is InstanceCreationExpression) {
    final ctor = x.constructorName.element;
    if (ctor != null && ctor.enclosingElement.name == 'Uri' && libOf(ctor) == 'dart:core') {
      return _uriCtor(ctor.name ?? '', x.argumentList, depth);
    }
    return null;
  }
  if (x is MethodInvocation) {
    final m = x.methodName.element;
    final name = x.methodName.name;
    if (name == 'toString' || name == 'replace' || name == 'resolve' && x.target != null) {
      if (name == 'resolve') {
        final a = eval(x.target, depth: depth + 1), b = eval(x.argumentList.arguments.firstOrNull?.argumentExpression, depth: depth + 1);
        if (a != null && b != null) return [...a, ...b];
      }
      return eval(x.target, depth: depth + 1);
    }
    if (m is ExecutableElement && libOf(m) == 'dart:core' && m.enclosingElement?.name == 'Uri') {
      return _uriCtor(name, x.argumentList, depth);
    }
    // inline a user-defined builder: `=> expr` or a single `return expr;`
    if (m is ExecutableElement) {
      final d = decls[base(m)];
      final ret = d == null ? null : singleReturn(d.body);
      if (ret != null) {
        final inner = eval(ret, depth: depth + 1);
        if (inner == null) return null;
        return subst(inner, argEnv(x.argumentList, depth));
      }
    }
    return null;
  }
  return null;
}

Tpl? _uriCtor(String ctor, ArgumentList args, int depth) {
  Expression? named(String n) =>
      args.arguments.whereType<NamedArgument>().where((a) => a.name.lexeme == n).firstOrNull?.argumentExpression;
  final pos = args.arguments.where((a) => a is! NamedArgument).map((a) => a.argumentExpression).toList();
  switch (ctor) {
    case 'new' || '':
      return eval(named('path'), depth: depth + 1);
    case 'parse' || 'tryParse' || 'file':
      return eval(pos.firstOrNull, depth: depth + 1);
    case 'https' || 'http':
      return pos.length > 1 ? eval(pos[1], depth: depth + 1) : [Lit('/')];
  }
  return null;
}

Expression? singleReturn(FunctionBody? b) {
  if (b is ExpressionFunctionBody) return b.expression;
  if (b is BlockFunctionBody) {
    final rets = <ReturnStatement>[];
    b.block.accept(_ReturnCollector(rets));
    if (rets.length == 1) return rets.single.expression;
  }
  return null;
}

class _ReturnCollector extends RecursiveAstVisitor<void> {
  final List<ReturnStatement> out;
  _ReturnCollector(this.out);
  @override
  void visitReturnStatement(ReturnStatement node) => out.add(node);
  @override
  void visitFunctionExpression(FunctionExpression node) {} // don't descend into closures
}

String holeName(Expression e) {
  final s = e.toSource();
  final m = RegExp(r'([A-Za-z_][A-Za-z0-9_]*)\W*$').firstMatch(s);
  return m?.group(1) ?? 'x';
}

Map<Element, Tpl?> argEnv(ArgumentList args, int depth) {
  final env = <Element, Tpl?>{};
  for (final a in args.arguments) {
    final p = a.correspondingParameter;
    if (p == null) continue;
    final v = eval(a.argumentExpression, depth: depth + 1);
    env[base(p)] = v ?? [Hole(holeName(a.argumentExpression))];
  }
  return env;
}

// ---------- call sites ----------

class Site {
  final AstNode node;
  final ExecutableElement callee;
  final ArgumentList args;
  final String file;
  final int line;
  final ExecutableElement? enclosing;
  Site(this.node, this.callee, this.args, this.file, this.line, this.enclosing);
}

final sites = <Site>[];
final callEdges = <Element, Set<Element>>{}; // callee -> callers (reverse graph)
final widgetClasses = <Element>{};

ExecutableElement? enclosingExec(AstNode n) {
  for (AstNode? p = n; p != null; p = p.parent) {
    if (p is MethodDeclaration) return p.declaredFragment?.element;
    if (p is FunctionDeclaration && p.parent is CompilationUnit) return p.declaredFragment?.element;
    if (p is ConstructorDeclaration) return p.declaredFragment?.element;
  }
  return null;
}

Element? enclosingNode(AstNode n) {
  // graph node: an executable, or a top-level/field variable whose initializer contains n (providers)
  for (AstNode? p = n; p != null; p = p.parent) {
    if (p is MethodDeclaration) return p.declaredFragment?.element;
    if (p is FunctionDeclaration && p.parent is CompilationUnit) return p.declaredFragment?.element;
    if (p is ConstructorDeclaration) return p.declaredFragment?.element;
    if (p is VariableDeclaration && (p.parent?.parent is TopLevelVariableDeclaration || p.parent?.parent is FieldDeclaration)) {
      return p.declaredFragment?.element;
    }
  }
  return null;
}

bool isWidgetType(InterfaceType t) =>
    t.allSupertypes.any((s) => s.element.name == 'Widget' || (s.element.name == 'State' && libOf(s.element).startsWith('package:flutter/')));

class SiteCollector extends RecursiveAstVisitor<void> {
  final ResolvedUnitResult unit;
  SiteCollector(this.unit);

  void _site(AstNode n, Element? callee, ArgumentList args) {
    if (callee is! ExecutableElement) return;
    sites.add(Site(n, callee, args, unit.path, unit.lineInfo.getLocation(n.offset).lineNumber, enclosingExec(n)));
  }

  void _edge(AstNode n, Element? target) {
    if (target == null) return;
    Element t = target;
    if (t is PropertyAccessorElement) t = t.variable;
    final from = enclosingNode(n);
    if (from == null) return;
    callEdges.putIfAbsent(base(t), () => {}).add(base(from));
  }

  @override
  void visitClassDeclaration(ClassDeclaration node) {
    final e = node.declaredFragment?.element;
    if (e != null && isWidgetType(e.thisType)) widgetClasses.add(e);
    super.visitClassDeclaration(node);
  }

  @override
  void visitMethodDeclaration(MethodDeclaration node) {
    final m = node.declaredFragment?.element;
    final cls = m?.enclosingElement;
    if (m != null && cls is InterfaceElement) {
      for (final st in cls.allSupertypes) {
        final over = st.getMethod(m.name ?? '') ?? st.getGetter(m.name ?? '');
        // only the app's own interfaces; framework base classes (State.build, ...) are hubs, not dispatch
        if (over != null && !libOf(over).startsWith('package:flutter/') && !libOf(over).startsWith('dart:') && !libOf(over).startsWith('package:riverpod') && !libOf(over).startsWith('package:flutter_riverpod')) {
          callEdges.putIfAbsent(base(m), () => {}).add(base(over));
        }
      }
    }
    super.visitMethodDeclaration(node);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    _site(node, node.methodName.element, node.argumentList);
    if (node.target is! SuperExpression) _edge(node, node.methodName.element);
    super.visitMethodInvocation(node);
  }

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    _site(node, node.constructorName.element, node.argumentList);
    _edge(node, node.constructorName.element);
    super.visitInstanceCreationExpression(node);
  }

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    // references to providers / getters / tear-offs
    final e = node.element;
    if (e is PropertyAccessorElement || e is TopLevelFunctionElement || e is MethodElement) {
      if (node.parent is! MethodInvocation || (node.parent as MethodInvocation).methodName != node) _edge(node, e);
    }
    super.visitSimpleIdentifier(node);
  }
}

// ---------- main ----------

void main(List<String> argv) async {
  final root = Directory(argv.first).absolute.path;
  final traces = argv.skip(1).toList();
  final sw = Stopwatch()..start();
  final coll = AnalysisContextCollection(includedPaths: ['$root/lib']);
  for (final ctx in coll.contexts) {
    for (final path in ctx.contextRoot.analyzedFiles()) {
      if (!path.endsWith('.dart')) continue;
      final r = await ctx.currentSession.getResolvedUnit(path);
      if (r is ResolvedUnitResult) units.add(r);
    }
  }
  final tResolve = sw.elapsedMilliseconds;
  for (final u in units) {
    u.unit.accept(Indexer(u));
    u.unit.accept(SiteCollector(u));
  }

  // fixpoint: builtin sinks, then wrappers derived from them
  Sink? sinkFor(ExecutableElement callee) {
    final d = derived[base(callee)];
    if (d != null) return d;
    final b = builtinSink(callee);
    if (b == null) return null;
    Element? param(String n) => callee.formalParameters.where((p) => p.name == n).firstOrNull;
    final up = param(b.url);
    if (up == null) return null;
    final mp = b.methodParam == null ? null : param(b.methodParam!);
    return Sink([ParamRef(base(up))], b.fixed != null ? [Lit(b.fixed!)] : (mp == null ? null : [ParamRef(base(mp))]),
        'builtin ${callee.enclosingElement?.name}.${callee.name}');
  }

  var rounds = 0;
  for (var changed = true; changed && rounds < 10; rounds++) {
    changed = false;
    for (final s in sites) {
      final sink = sinkFor(s.callee);
      if (sink == null || s.enclosing == null) continue;
      final env = argEnv(s.args, 0);
      final url = subst(sink.url, env);
      final method = sink.method == null ? null : subst(sink.method, env);
      final enc = base(s.enclosing!);
      if ((shapesUrl(url) || hasParamRef(method)) && !derived.containsKey(enc)) {
        derived[enc] = Sink(url!, method, 'wrapper');
        changed = true;
      }
    }
  }

  // emit operations
  final ops = <({String method, String path, Site site})>[];
  var unresolved = 0;
  for (final s in sites) {
    final sink = sinkFor(s.callee);
    if (sink == null) continue;
    final env = argEnv(s.args, 0);
    final url = subst(sink.url, env);
    final method = sink.method == null ? null : subst(sink.method, env);
    if (shapesUrl(url) || hasParamRef(method)) continue; // wrapper internals
    final url2 = holeify(url);
    if (url2 == null || url2.isEmpty || url2.every((p) => p is Hole)) unresolved++;
    ops.add((method: method == null ? '?' : show(method), path: show(url), site: s));
  }
  final tTotal = sw.elapsedMilliseconds;

  print('files resolved: ${units.length}  resolve ${tResolve}ms  total ${tTotal}ms  fixpoint rounds: $rounds');
  print('wrappers discovered: ${derived.length}');
  for (final e in derived.entries) {
    print('  ${e.key.enclosingElement?.name}.${e.key.name}  url=${show(e.value.url)} method=${show(e.value.method)}');
  }
  print('operations: ${ops.length}  (fully unresolved url: $unresolved)');
  final rel = (String p) => p.replaceFirst('$root/', '');
  for (final o in ops) {
    print('  ${o.method.padRight(6)} ${o.path}   ${rel(o.site.file)}:${o.site.line} in ${o.site.enclosing?.enclosingElement?.name}.${o.site.enclosing?.name}');
  }

  // reverse trace for selected endpoints up to widget classes
  for (final t in traces) {
    final hits = ops.where((o) => o.path.contains(t)).toList();
    print('\n=== trace "$t": ${hits.length} call site(s)');
    for (final h in hits) {
      final start = h.site.enclosing;
      if (start == null) continue;
      final seen = <Element>{base(start)};
      final parent = <Element, Element>{};
      final q = [base(start)];
      final widgets = <String>{};
      while (q.isNotEmpty) {
        final cur = q.removeLast();
        for (final caller in callEdges[cur] ?? const <Element>{}) {
          if (seen.add(caller)) { q.add(caller); parent[caller] = cur; }
        }
      }
      for (final e in seen) {
        Element? c = e.enclosingElement;
        if (c is InterfaceElement && widgetClasses.contains(c)) widgets.add(c.name ?? '?');
      }
      final roots = seen.where((e) => (callEdges[e] ?? const {}).isEmpty).map((e) => '${e.enclosingElement is InterfaceElement ? '${e.enclosingElement!.name}.' : ''}${e.name}').toSet();
      print('  ${h.method} ${h.path} @ ${rel(h.site.file)}:${h.site.line}: ${seen.length} upstream nodes');
      final probe = Platform.environment['PROBE'];
      if (probe != null) {
        for (final e in seen.where((e) => e.enclosingElement?.name == probe)) {
          final chain = <String>[];
          for (Element? c = e; c != null; c = parent[c]) chain.add('${c.enclosingElement?.name}.${c.name}');
          print('     path: ${chain.join('  <-callee-  ')}');
          break;
        }
      }
      print('     widgets: ${widgets.toList()..sort()}');
      print('     roots:   ${roots.toList()..sort()}');
    }
  }
}
