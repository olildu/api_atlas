import 'package:args/command_runner.dart';

import '../check/graphql_schema.dart';
import '../check/openapi.dart';
import '../out/style.dart';
import '../usage/render.dart';
import '../usage/usage.dart';
import 'console.dart';
import 'diff_command.dart';
import 'docs.dart';
import 'runner.dart';

class UsageCommand extends Command<int> implements Documented {
  UsageCommand(this.console, this.scanner, this.refScanner) {
    argParser
      ..addOption(
        'graphql-schema',
        valueHelp: 'file',
        help: 'GraphQL schema, as SDL or an introspection result in JSON. Matches `Type.field` exactly.',
      )
      ..addFlag(
        'unused',
        negatable: false,
        help: 'List the schema fields no operation selects, instead of looking for a target.',
      )
      ..addMultiOption(
        'refs',
        valueHelp: 'ref1,ref2',
        help: 'Also scan the project at these git refs, such as release tags.',
      )
      ..addFlag('json', negatable: false, help: 'Print JSON (versioned schema).');
  }

  final Console console;
  final Scanner scanner;
  final RefScanner refScanner;

  @override
  String get name => 'usage';

  @override
  String get description =>
      'Show where the app uses an endpoint or GraphQL field, or which schema fields it never uses.';

  @override
  String get invocation => '${runner!.executableName} $name (<target> | --unused --graphql-schema <file>) [path]';

  @override
  CommandDocs get docs => const CommandDocs(
    title: 'Find who uses an endpoint or field',
    plain:
        'Prints every operation in the app that uses a REST endpoint or a GraphQL field, with the line it is '
        'sent from and the wrappers it goes through. With `--unused`, lists the fields of a GraphQL schema that '
        'no operation selects.',
    why:
        'Use it on the backend side before changing or removing an endpoint or field: it tells you which calls '
        'break, and with `--refs`, which released versions of the app still need it.',
    example: 'api_atlas usage /v1/orders/{id}',
    exampleOutput: '''
/v1/orders/{id}  1 operation from 1 place

  GET  https://api.example.com/v1/orders/{id}
      orders_api.dart:18  via ApiClient.get''',
    exitCodes: {
      0: 'The target is used somewhere, or `--unused` finished.',
      1: 'Nothing uses the target, in the working tree or any of the `--refs`.',
      64: "The target can't be read, the schema has no such type or field, or `--unused` was given without a schema.",
      66: 'The schema could not be read or parsed, the project could not be loaded, or a ref could not be checked out.',
    },
    guides: [
      DocGuide('Targets', [
        'A REST target is a path, `/users/{id}`, optionally after a method, `GET /users/{id}`, or a full URL, '
            '`https://api.example.com/users/{id}`, which also has to match the base URL. Paths are matched '
            'segment by segment as in `check`: placeholder names don\'t matter, `/users/42` matches the app\'s '
            '`/users/{id}`, and the base URL\'s path may be left out.',
        'A GraphQL target is a field. `User.email` names a type and a field; `me.email` and `email` are paths '
            'matched against the end of every path an operation selects, so `email` matches `me.email` and '
            '`orders.customer.email`. `Query.me` matches the top-level `me` of queries.',
        'Without a schema, `User.email` matches any field named `email`, and the output says so. With '
            '`--graphql-schema`, each operation is walked through the schema, following fragments and '
            '`... on Type`, and only fields selected on `User` match.',
        "Calls whose URL is only known at runtime, and GraphQL documents that couldn't be read in full, can't "
            'be ruled out; they are counted on the last line.',
        'The `--json` output, for a target and for `--unused`, is described by the JSON Schema in '
            '[`doc/schemas/usage.schema.json`](https://github.com/olildu/api_atlas/blob/main/doc/schemas/usage.schema.json).',
      ]),
      DocGuide('Released versions', [
        '`--refs v1.40,v1.41` scans the project at each git ref as well, the same way `diff` does, and shows '
            'per ref whether the target is used and where. Use release tags to see which shipped versions '
            'still call an endpoint or select a field.',
        'The exit code covers every scan: 1 only when neither the working tree nor any ref uses the target, '
            'so `api_atlas usage User.email --refs v1.40` can gate a removal in a script.',
      ]),
      DocGuide('Unused fields', [
        '`--unused --graphql-schema schema.graphql` lists every field of every object and interface type, not '
            'only the roots, that no operation selects, grouped by type. With `--refs`, a field is listed only '
            'when no scanned version selects it.',
        'A field counts on the type it is selected on: `node { id }` on a `Node` interface uses `Node.id`, '
            'not `User.id`. Operations whose document could not be read in full are '
            'counted on the last line, since a field they select may be listed.',
      ]),
    ],
  );

  @override
  void printUsage() => console.out.writeln(usage);

  @override
  Future<int> run() async {
    final results = argResults!;
    final unused = results.flag('unused');
    final (targetText, path) = switch ((unused, results.rest)) {
      (true, []) => (null, '.'),
      (true, [final path]) => (null, path),
      (true, _) => usageException('With --unused, give at most one path.'),
      (false, [final target]) => (target, '.'),
      (false, [final target, final path]) => (target, path),
      (false, []) => usageException('Give what to look for, such as User.email or GET /users/{id}.'),
      (false, _) => usageException('Give one target and at most one path.'),
    };
    final target = targetText == null
        ? null
        : UsageTarget.parse(targetText) ??
              usageException(
                'Not a target: $targetText. Give a path (/users/{id}), a method and path, or a GraphQL field '
                '(User.email, me.email).',
              );
    final schemaPath = results.option('graphql-schema');
    if (unused && schemaPath == null) usageException('--unused needs the schema: --graphql-schema <file>.');
    final refs = [
      for (final ref in results.multiOption('refs'))
        if (ref.trim().isNotEmpty) ref.trim(),
    ];

    final GraphqlSchema? schema;
    try {
      schema = schemaPath == null ? null : await GraphqlSchema.load(schemaPath);
    } on SpecException catch (e) {
      console.err.writeln(e.message);
      return 66;
    }
    if (target case FieldTarget(:final type?, :final field) when schema != null) {
      if (!schema.hasFields(type)) usageException('$schemaPath has no object or interface type $type.');
      if (schema.fieldType(type, field) == null) usageException('$type has no field $field in $schemaPath.');
    }

    final inventory = await scanner(path);
    final past = [for (final ref in refs) (ref: ref, inventory: await refScanner(path, ref))];
    final style = console.outIsTerminal ? Style(color: console.color, width: console.width) : null;

    if (target == null) {
      final report = unusedFields([inventory, for (final scan in past) scan.inventory], schema!);
      console.out.write(
        results.flag('json')
            ? renderUnusedJson(inventory, report, schema: schemaPath!, refs: refs)
            : renderUnusedText(report, refs: refs, style: style),
      );
      return 0;
    }

    final scans = <ScanUsage>[
      (ref: null, usage: findUsage(inventory, target, schema: schema)),
      for (final scan in past) (ref: scan.ref, usage: findUsage(scan.inventory, target, schema: schema)),
    ];
    console.out.write(
      results.flag('json')
          ? renderUsageJson(inventory, target, scans)
          : renderUsageText(target, scans, style: style, byName: schema == null && needsSchema(target)),
    );
    return scans.any((scan) => scan.usage.uses.isNotEmpty) ? 0 : 1;
  }
}
