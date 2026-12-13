import '../inventory/operation.dart';
import 'facts.dart';
import 'template.dart';

/// Who calls whom in the workspace, kept for following a backend call back to
/// the screens that lead to it.
///
/// Edges are calls, constructor calls and tear-offs (`onPressed: _save`).
/// A call to a method that subclasses override may run any override, so the
/// callers of the overridden method count as callers of each override.
class CallGraph {
  CallGraph({required this.relative});

  /// Turns an absolute path into the one operations are reported with.
  final String Function(String file) relative;

  final _callers = <String, List<CallEdge>>{};
  final _overridden = <String, Set<String>>{};
  final _sites = <String, CallEdge>{};
  final _memberClass = <String, String>{};
  final _blocMentions = <String, Set<String>>{};

  /// Classes of every file added, keyed by id.
  final classes = <String, ClassFacts>{};

  void add(FileFacts facts) {
    classes.addAll(facts.classes);
    _memberClass.addAll(facts.members);
    for (final site in facts.calls) {
      // A field initializer runs as part of its class.
      final caller = site.caller ?? site.enclosingClass;
      if (site.caller == null && caller != null) _memberClass[caller] = caller;
      final edge = CallEdge(
        caller: caller,
        callee: site.callee,
        location: SourceLocation(relative(site.file), site.line, site.column),
        inClosure: site.inClosure,
        inLoop: site.inLoop,
        ignored: site.ignored,
      );
      _sites['${edge.location}:${site.column}'] = edge;
      if (caller != null) _callers.putIfAbsent(site.callee, () => []).add(edge);
    }
    for (final tearOff in facts.tearOffs) {
      _callers.putIfAbsent(tearOff.callee, () => []).add(CallEdge(caller: tearOff.caller, callee: tearOff.callee));
    }
    for (final MapEntry(key: overridden, value: overriders) in facts.overrides.entries) {
      for (final id in overriders) {
        _overridden.putIfAbsent(id, () => {}).add(overridden);
      }
    }
    for (final MapEntry(key: bloc, value: mentions) in facts.blocMentions.entries) {
      _blocMentions.putIfAbsent(bloc, () => {}).addAll(mentions);
    }
  }

  /// Edges are written once and referred to by index, so a call that is both
  /// a site and a caller's edge stays one object.
  Map<String, Object?> toJson() {
    final edges = <CallEdge>[];
    final index = Map<CallEdge, int>.identity();
    int indexOf(CallEdge edge) => index.putIfAbsent(edge, () {
      edges.add(edge);
      return edges.length - 1;
    });
    final sites = {for (final MapEntry(:key, :value) in _sites.entries) key: indexOf(value)};
    final callers = {
      for (final MapEntry(:key, :value) in _callers.entries) key: [for (final edge in value) indexOf(edge)],
    };
    return {
      'edges': [for (final edge in edges) edge.toJson()],
      'sites': sites,
      'callers': callers,
      'overridden': {for (final MapEntry(:key, :value) in _overridden.entries) key: value.toList()},
      'memberClass': _memberClass,
      'blocMentions': {for (final MapEntry(:key, :value) in _blocMentions.entries) key: value.toList()},
      'classes': {for (final MapEntry(:key, :value) in classes.entries) key: value.toJson()},
    };
  }

  factory CallGraph.fromJson(Map<String, Object?> json, {required String Function(String file) relative}) {
    final graph = CallGraph(relative: relative);
    final edges = [for (final e in json['edges'] as List) CallEdge.fromJson(e as Map<String, Object?>)];
    for (final MapEntry(:key, :value) in (json['sites'] as Map<String, Object?>).entries) {
      graph._sites[key] = edges[value as int];
    }
    for (final MapEntry(:key, :value) in (json['callers'] as Map<String, Object?>).entries) {
      graph._callers[key] = [for (final i in value as List) edges[i as int]];
    }
    Map<String, Set<String>> sets(Object? json) => {
      for (final MapEntry(:key, :value) in (json as Map<String, Object?>).entries)
        key: {...(value as List).cast<String>()},
    };
    graph._overridden.addAll(sets(json['overridden']));
    graph._memberClass.addAll((json['memberClass'] as Map<String, Object?>).cast<String, String>());
    graph._blocMentions.addAll(sets(json['blocMentions']));
    for (final MapEntry(:key, :value) in (json['classes'] as Map<String, Object?>).entries) {
      graph.classes[key] = ClassFacts.fromJson(value as Map<String, Object?>);
    }
    return graph;
  }

  /// The call written at [location], if it was a call to the workspace or a
  /// client.
  CallEdge? site(SourceLocation location) => _sites['$location:${location.column}'];

  /// Calls and tear-offs of [member], including calls to a method it
  /// overrides.
  Iterable<CallEdge> callersOf(String member) sync* {
    yield* _callers[member] ?? const [];
    for (final overridden in _overridden[member] ?? const <String>{}) {
      yield* _callers[overridden] ?? const [];
    }
  }

  /// The class [member] is declared in, when it is in one.
  ClassFacts? classOf(String member) => classes[_memberClass[member]];

  /// Widgets and states that name the Bloc [member] belongs to.
  Iterable<ClassFacts> mentionsOfBloc(String member) sync* {
    final bloc = _memberClass[member];
    for (final id in _blocMentions[bloc] ?? const <String>{}) {
      final mention = classes[id];
      if (mention != null && mention.kind != ClassKind.other && mention.kind != ClassKind.bloc) yield mention;
    }
  }

  /// Members reachable going up from [starts], up to [depth] calls away,
  /// stopping at widgets. Used to decide which files to resolve next.
  Set<String> reachable(Iterable<String> starts, {required int depth}) {
    final seen = <String>{...starts};
    var frontier = seen.toList();
    for (var level = 0; level < depth && frontier.isNotEmpty; level++) {
      final next = <String>[];
      for (final member in frontier) {
        if (_isScreen(classOf(member))) continue;
        for (final edge in callersOf(member)) {
          if (seen.add(edge.caller!)) next.add(edge.caller!);
        }
      }
      frontier = next;
    }
    return seen;
  }

  /// What leads to the call written at [location]: the nearest widget on each
  /// path up the call graph, or the Blocs it passes through when no path
  /// reaches a widget. Empty when nothing does.
  ///
  /// A Bloc's event handlers have no callers: `bloc.add(Load())` and
  /// `on<Load>(_onLoad)` are not calls. When the walk reaches a Bloc's
  /// constructor, where handlers are registered, or a Bloc member nothing
  /// calls, the widgets that name that Bloc's type count as reaching it. The
  /// places that create the Bloc are followed only when no widget names it.
  List<Entry> entriesOf(SourceLocation location, {int depth = 12, int limit = 4000}) {
    final start = site(location)?.caller;
    if (start == null) return const [];
    final screens = <String, Entry>{};
    final blocs = <String, Entry>{};
    final seen = <String>{start};
    var frontier = [(member: start, through: <String>[])];
    for (var level = 0; level <= depth && frontier.isNotEmpty && seen.length < limit; level++) {
      final next = <({String member, List<String> through})>[];
      for (final (:member, :through) in frontier) {
        final owner = classOf(member);
        if (_isScreen(owner)) {
          final name = owner!.widget ?? owner.name;
          screens.putIfAbsent(
            name,
            () => Entry(name: name, kind: owner.kind, file: owner.file, member: shortName(member), through: through),
          );
          continue;
        }
        final path = [_display(member, owner), ...through];
        var callers = callersOf(member).toList();
        if (owner != null && owner.kind == ClassKind.bloc) {
          blocs.putIfAbsent(
            owner.name,
            () => Entry(name: owner.name, kind: ClassKind.bloc, file: owner.file, through: through),
          );
          final constructor = _isConstructor(member, owner);
          if (callers.isEmpty || constructor) {
            final mentions = mentionsOfBloc(member).toList();
            for (final mention in mentions) {
              final name = mention.widget ?? mention.name;
              screens.putIfAbsent(name, () => Entry(name: name, kind: mention.kind, file: mention.file, through: path));
            }
            // Where the Bloc is created only matters when no widget uses it.
            if (constructor && mentions.isNotEmpty) callers = const [];
          }
        }
        for (final edge in callers) {
          if (seen.add(edge.caller!)) next.add((member: edge.caller!, through: path));
        }
      }
      frontier = next;
    }
    return screens.isNotEmpty ? screens.values.toList() : blocs.values.toList();
  }

  bool _isScreen(ClassFacts? owner) =>
      owner != null && (owner.kind == ClassKind.widget || owner.kind == ClassKind.state);

  /// The unnamed constructor, whose id is the class's own.
  bool _isConstructor(String member, ClassFacts owner) => shortName(member) == owner.name;

  /// `OrdersRepository.fetch`, or the bare name of a top-level function.
  String _display(String member, ClassFacts? owner) {
    final name = shortName(member);
    if (owner == null || name == owner.name) return name;
    return '${owner.name}.$name';
  }
}

/// One call, or one tear-off, from [caller] to [callee].
class CallEdge {
  const CallEdge({
    required this.caller,
    required this.callee,
    this.location,
    this.inClosure = false,
    this.inLoop = false,
    this.ignored = false,
  });

  /// Id of the member the call is written in, or of the class for a field
  /// initializer. Null only for a call outside any class or member.
  final String? caller;
  final String callee;

  /// Null for a tear-off.
  final SourceLocation? location;
  final bool inClosure;
  final bool inLoop;
  final bool ignored;

  factory CallEdge.fromJson(Map<String, Object?> json) => CallEdge(
    caller: json['caller'] as String?,
    callee: json['callee'] as String,
    location: switch (json['location']) {
      final Map<String, Object?> location => SourceLocation.fromJson(location),
      _ => null,
    },
    inClosure: json['inClosure'] == true,
    inLoop: json['inLoop'] == true,
    ignored: json['ignored'] == true,
  );

  Map<String, Object?> toJson() => {
    'caller': ?caller,
    'callee': callee,
    'location': ?location?.toJson(),
    if (inClosure) 'inClosure': true,
    if (inLoop) 'inLoop': true,
    if (ignored) 'ignored': true,
  };
}

/// A widget, or a Bloc when no widget was reached, that leads to a call.
class Entry {
  const Entry({required this.name, required this.kind, required this.file, required this.through, this.member});

  /// The widget's name. For a `State`, the name of its widget.
  final String name;
  final ClassKind kind;

  /// The widget's member the walk reached, such as `build` or `initState`.
  /// Null when the widget was linked through a Bloc it names.
  final String? member;

  /// Absolute path of the class's file.
  final String file;

  /// Members between the entry and the call, nearest the entry first.
  final List<String> through;
}
