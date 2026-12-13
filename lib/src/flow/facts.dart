import '../clients/clients.dart';
import 'template.dart';

/// A call to a client API or to a workspace function that might wrap one.
class CallSite {
  CallSite({
    required this.callee,
    required this.calleeName,
    required this.caller,
    required this.callerName,
    required this.args,
    required this.sources,
    required this.file,
    required this.line,
    required this.column,
    this.client,
    this.ignored = false,
    this.inClosure = false,
    this.inLoop = false,
    this.returned = false,
    this.enclosingClass,
  });

  final String callee;
  final String calleeName;

  /// Id of the enclosing method or function. Null in field initializers,
  /// which can't be wrappers.
  final String? caller;
  final String? callerName;

  /// Argument templates keyed by parameter id.
  final Map<String, Template> args;

  /// Argument source text keyed by parameter id, for unresolved operations.
  final Map<String, String> sources;

  /// Absolute path.
  final String file;
  final int line;
  final int column;

  /// Set when [callee] is a client API. Its URL, method and the client's
  /// base URL are then in [args] under [urlKey], [methodKey] and [baseKey].
  final ClientCall? client;

  /// Marked with `// api_atlas: ignore` on its line or the line above. Still
  /// used to learn wrappers, never reported.
  final bool ignored;

  /// Inside a closure within [caller], so it runs when the closure does
  /// rather than when [caller] does.
  final bool inClosure;

  /// Runs once per element of a collection: inside a `for (x in xs)` loop or
  /// an iteration callback such as `forEach` or `map`.
  final bool inLoop;

  /// The value [caller] returns, as in `static Req daily() => Req(...)`.
  final bool returned;

  /// Id of the class a field initializer making this call belongs to. Only
  /// set when [caller] is null.
  final String? enclosingClass;

  factory CallSite.fromJson(Map<String, Object?> json) => CallSite(
    callee: json['callee'] as String,
    calleeName: json['calleeName'] as String,
    caller: json['caller'] as String?,
    callerName: json['callerName'] as String?,
    args: _templates(json['args']),
    sources: (json['sources'] as Map<String, Object?>).cast<String, String>(),
    file: json['file'] as String,
    line: json['line'] as int,
    column: json['column'] as int,
    client: switch (json['client']) {
      final Map<String, Object?> client => ClientCall.fromJson(client),
      _ => null,
    },
    ignored: json['ignored'] == true,
    inClosure: json['inClosure'] == true,
    inLoop: json['inLoop'] == true,
    returned: json['returned'] == true,
    enclosingClass: json['enclosingClass'] as String?,
  );

  Map<String, Object?> toJson() => {
    'callee': callee,
    'calleeName': calleeName,
    'caller': ?caller,
    'callerName': ?callerName,
    'args': _templatesJson(args),
    'sources': sources,
    'file': file,
    'line': line,
    'column': column,
    'client': ?client?.toJson(),
    if (ignored) 'ignored': true,
    if (inClosure) 'inClosure': true,
    if (inLoop) 'inLoop': true,
    if (returned) 'returned': true,
    'enclosingClass': ?enclosingClass,
  };
}

const urlKey = '#url';
const methodKey = '#method';
const baseKey = '#base';
const graphqlKey = '#graphql';

/// A function that sends whatever URL its caller gives it, directly or
/// through other wrappers.
class Wrapper {
  const Wrapper({
    required this.url,
    required this.method,
    required this.client,
    required this.via,
    this.endpoint,
    this.requestObject,
  });

  /// In terms of the wrapper's own parameters. For GraphQL, the document.
  final Template url;

  /// The GraphQL endpoint, when the wrapper's client names one. For a REST
  /// wrapper, a base URL its URL is joined to once known.
  final Template? endpoint;

  /// Id of the request object's constructor the call goes through, if any.
  final String? requestObject;

  final Template? method;
  final String client;

  /// Ids of the wrappers further down, nearest first.
  final List<String> via;

  factory Wrapper.fromJson(Map<String, Object?> json) => Wrapper(
    url: Template.fromJson(json['url']),
    method: json['method'] == null ? null : Template.fromJson(json['method']),
    client: json['client'] as String,
    via: (json['via'] as List).cast<String>(),
    endpoint: json['endpoint'] == null ? null : Template.fromJson(json['endpoint']),
    requestObject: json['requestObject'] as String?,
  );

  Map<String, Object?> toJson() => {
    'url': url.toJson(),
    'method': ?method?.toJson(),
    'client': client,
    'via': via,
    'endpoint': ?endpoint?.toJson(),
    'requestObject': ?requestObject,
  };
}

/// What one resolved file contributes to the solver.
class FileFacts {
  final calls = <CallSite>[];

  /// Single-expression functions and getters that build a value, keyed by id.
  final builders = <String, Template>{};

  /// Initializers of top-level variables and fields, keyed by id.
  final variables = <String, Template>{};

  /// Values assigned to client variables after they are declared, as in
  /// `client = GraphQLClient(...)` in a startup function, keyed by the
  /// variable's id. Each is one alternative.
  final assignments = <String, List<Template>>{};

  /// Values registered with a dependency injection container, keyed by the
  /// id lookups of that type use, and the base URLs of the Chopper clients a
  /// service is given to. Each registration is one alternative.
  final injections = <String, List<Template>>{};

  /// Wrappers known from declarations alone, such as Retrofit interface
  /// methods, keyed by the method's id. Their URLs use [Param]s of that method.
  final declaredWrappers = <String, Wrapper>{};

  /// Members declared in this file, keyed by the id of the workspace member
  /// they override. A call to the overridden member may run any of them.
  final overrides = <String, Set<String>>{};

  /// Ids of methods that re-implement a client API, such as a `BaseClient`
  /// subclass's `get`. They are reached through the client interface.
  final clientOverrides = <String>{};

  /// Workspace files declaring something this file refers to.
  final references = <String>{};

  /// Classes declared in this file, keyed by id.
  final classes = <String, ClassFacts>{};

  /// The class each method or constructor of this file belongs to, keyed by
  /// the member's id.
  final members = <String, String>{};

  /// Workspace functions and methods used as values here, such as the
  /// handler in `on<Load>(_onLoad)` or `onPressed: _save`.
  final tearOffs = <TearOff>[];

  /// Classes of this file that name a Bloc or Cubit type, keyed by the
  /// Bloc's id: `context.read<OrdersBloc>()`, `BlocBuilder<OrdersBloc, ...>`.
  final blocMentions = <String, Set<String>>{};

  /// Where each method, constructor and top-level function of this file is
  /// declared, keyed by id. Used to point at wrappers.
  final declarations = <String, MemberLocation>{};

  FileFacts();

  /// Facts saved by [toJson], read back without the analyzer.
  factory FileFacts.fromJson(Map<String, Object?> json) {
    final facts = FileFacts();
    facts.calls.addAll([for (final c in json['calls'] as List) CallSite.fromJson(c as Map<String, Object?>)]);
    facts.builders.addAll(_templates(json['builders']));
    facts.variables.addAll(_templates(json['variables']));
    facts.assignments.addAll(_alternatives(json['assignments']));
    facts.injections.addAll(_alternatives(json['injections']));
    for (final MapEntry(:key, :value) in (json['declaredWrappers'] as Map<String, Object?>).entries) {
      facts.declaredWrappers[key] = Wrapper.fromJson(value as Map<String, Object?>);
    }
    facts.overrides.addAll(_sets(json['overrides']));
    facts.clientOverrides.addAll((json['clientOverrides'] as List).cast<String>());
    facts.references.addAll((json['references'] as List).cast<String>());
    for (final MapEntry(:key, :value) in (json['classes'] as Map<String, Object?>).entries) {
      facts.classes[key] = ClassFacts.fromJson(value as Map<String, Object?>);
    }
    facts.members.addAll((json['members'] as Map<String, Object?>).cast<String, String>());
    for (final t in json['tearOffs'] as List) {
      final [caller as String, callee as String] = t as List;
      facts.tearOffs.add(TearOff(caller: caller, callee: callee));
    }
    facts.blocMentions.addAll(_sets(json['blocMentions']));
    for (final MapEntry(:key, :value) in (json['declarations'] as Map<String, Object?>).entries) {
      facts.declarations[key] = MemberLocation.fromJson(value as List);
    }
    return facts;
  }

  Map<String, Object?> toJson() => {
    'calls': [for (final c in calls) c.toJson()],
    'builders': _templatesJson(builders),
    'variables': _templatesJson(variables),
    'assignments': _alternativesJson(assignments),
    'injections': _alternativesJson(injections),
    'declaredWrappers': {for (final MapEntry(:key, :value) in declaredWrappers.entries) key: value.toJson()},
    'overrides': {for (final MapEntry(:key, :value) in overrides.entries) key: value.toList()},
    'clientOverrides': clientOverrides.toList(),
    'references': references.toList(),
    'classes': {for (final MapEntry(:key, :value) in classes.entries) key: value.toJson()},
    'members': members,
    'tearOffs': [
      for (final t in tearOffs) [t.caller, t.callee],
    ],
    'blocMentions': {for (final MapEntry(:key, :value) in blocMentions.entries) key: value.toList()},
    'declarations': {for (final MapEntry(:key, :value) in declarations.entries) key: value.toJson()},
  };
}

/// Where a member's name is written.
class MemberLocation {
  const MemberLocation({required this.file, required this.line, required this.column});

  /// Absolute path.
  final String file;
  final int line;
  final int column;

  factory MemberLocation.fromJson(List<Object?> json) =>
      MemberLocation(file: json[0] as String, line: json[1] as int, column: json[2] as int);

  List<Object?> toJson() => [file, line, column];
}

Map<String, Template> _templates(Object? json) => {
  for (final MapEntry(:key, :value) in (json as Map<String, Object?>).entries) key: Template.fromJson(value),
};

Map<String, Object?> _templatesJson(Map<String, Template> templates) => {
  for (final MapEntry(:key, :value) in templates.entries) key: value.toJson(),
};

Map<String, List<Template>> _alternatives(Object? json) => {
  for (final MapEntry(:key, :value) in (json as Map<String, Object?>).entries)
    key: [for (final t in value as List) Template.fromJson(t)],
};

Map<String, Object?> _alternativesJson(Map<String, List<Template>> alternatives) => {
  for (final MapEntry(:key, :value) in alternatives.entries) key: [for (final t in value) t.toJson()],
};

Map<String, Set<String>> _sets(Object? json) => {
  for (final MapEntry(:key, :value) in (json as Map<String, Object?>).entries) key: {...(value as List).cast<String>()},
};

/// What a class is, as far as finding screens goes.
enum ClassKind {
  /// A Flutter widget.
  widget,

  /// A widget's `State`.
  state,

  /// A Bloc or Cubit.
  bloc,
  other,
}

class ClassFacts {
  const ClassFacts({required this.name, required this.kind, required this.file, required this.line, this.widget});

  final String name;
  final ClassKind kind;

  /// For a `State<W>`, the name of `W`.
  final String? widget;

  /// Absolute path.
  final String file;
  final int line;

  factory ClassFacts.fromJson(Map<String, Object?> json) => ClassFacts(
    name: json['name'] as String,
    kind: ClassKind.values.byName(json['kind'] as String),
    widget: json['widget'] as String?,
    file: json['file'] as String,
    line: json['line'] as int,
  );

  Map<String, Object?> toJson() => {'name': name, 'kind': kind.name, 'widget': ?widget, 'file': file, 'line': line};
}

/// A workspace function or method referred to without being called.
class TearOff {
  const TearOff({required this.caller, required this.callee});

  final String caller;
  final String callee;
}
