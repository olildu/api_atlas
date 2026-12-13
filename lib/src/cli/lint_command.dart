import 'dart:io';

import 'package:args/command_runner.dart';

import '../lint/lint.dart';
import '../lint/report.dart';
import '../out/github.dart';
import '../out/style.dart';
import 'console.dart';
import 'docs.dart';
import 'runner.dart';

class LintCommand extends Command<int> implements Documented {
  LintCommand(this.console, this.scanner) {
    argParser
      ..addOption(
        'format',
        valueHelp: 'format',
        allowed: [for (final f in OutputFormat.values) f.name],
        help: 'Output format. github prints one GitHub Actions annotation per finding.',
      )
      ..addFlag('json', negatable: false, help: 'Print JSON (versioned schema). Same as --format json.')
      ..addFlag('md', negatable: false, help: 'Print Markdown for a pull-request comment. Same as --format md.')
      ..addOption('output', abbr: 'o', valueHelp: 'file', help: 'Write to a file instead of stdout.')
      ..addOption(
        'fail-on',
        valueHelp: 'severity',
        allowed: [for (final s in Severity.values) s.name],
        defaultsTo: Severity.error.name,
        help: 'Exit with 1 when a finding is this severe or more.',
      );
  }

  final Console console;
  final CallerScanner scanner;

  @override
  String get name => 'lint';

  @override
  String get description => 'Find backend calls that waste requests or are unsafe to release.';

  @override
  String get invocation => '${runner!.executableName} $name [path]';

  @override
  CommandDocs get docs => const CommandDocs(
    title: 'Find wasteful or unsafe calls',
    plain:
        'Checks every backend call for requests sent on each rebuild or once per element of a loop, plain '
        'HTTP, development hosts, secrets in URLs, and the same call written in many places.',
    why:
        'Run it in CI to stop a release that talks to a staging server or sends an API key in a URL, and '
        'now and then to find requests that fire far more often than they need to.',
    example: 'api_atlas lint test/fixtures/lint',
    exampleOutput: '''
Errors  3
  insecure-http  client.dart:6 +1
    http://staging.example.com is plain HTTP: anyone on the network can read and change its 2 calls.
    Fix: Use https://, and serve the backend over TLS if it is not already.
  secret-in-url  client.dart:12
    GET https://maps.example.com/v1/geocode sends `key` in the URL, where server and proxy logs and the browser history keep it.
    Fix: Send it in a header such as Authorization, or in the request body.
  secret-in-url  dio_client.dart:6
    GET https://api.example.com/v1/session sends `password` in the URL, where server and proxy logs and the browser history keep it.
    Fix: Send it in a header such as Authorization, or in the request body.

Warnings  6
  call-in-build  products_screen.dart:12
    GET http://staging.example.com/v1/health (lib/client.dart:6) is sent from build, which runs on every rebuild.
    Fix: Start it in initState or a Bloc, or keep the Future in a field and give that to the FutureBuilder.
  call-in-build  products_screen.dart:14
    GET http://10.0.2.2:8080/v1/ping (lib/client.dart:17) is sent from build, which runs on every rebuild.
    Fix: Start it in initState or a Bloc, or keep the Future in a field and give that to the FutureBuilder.
  call-in-loop  sync.dart:5
    GET http://staging.example.com/v1/products/{id} (lib/client.dart:9) is sent once per element of a loop.
    Fix: Fetch the elements in one request if the backend allows it, or cache by key.
  call-in-loop  sync.dart:7
    GET http://staging.example.com/v1/products/{id} (lib/client.dart:9) is sent once per element of a loop.
    Fix: Fetch the elements in one request if the backend allows it, or cache by key.
  dev-host  client.dart:6 +1
    http://staging.example.com names a staging server, so a release build would send its 2 calls there.
    Fix: Read the base URL from the build flavor or --dart-define, or ignore the call if it is debug-only.
  dev-host  client.dart:17
    http://10.0.2.2:8080 is a local or emulator address, so a release build would send its call there.
    Fix: Read the base URL from the build flavor or --dart-define, or ignore the call if it is debug-only.

Info  1
  duplicate-call  dio_client.dart:8 +2
    GET https://api.example.com/v1/config is sent from 3 places; a change to it has to be made in each.
    Fix: Send it from one repository or service method and call that.

3 errors · 6 warnings · 1 info''',
    exitCodes: {
      0: 'No finding is as severe as `--fail-on`.',
      1: 'At least one finding is as severe as `--fail-on` or more.',
      66: 'The project could not be loaded.',
    },
    guides: [
      DocGuide('Rules', [
        '`call-in-build` (warning): a request sent while a widget builds, from its `build` method or a member '
            'that `build` calls, up to three calls away. `build` runs on every rebuild, so the request goes out '
            "again each time. Closures in `build`, such as `onPressed`, don't count, and neither do "
            "graphql_flutter's `Query` widgets and hooks. Fix: start it in `initState` or a Bloc, or keep the "
            '`Future` in a field.',
        '`call-in-loop` (warning): a request sent once per element of a collection: written in the body of a '
            '`for (x in xs)` loop or collection `for`, or in a callback given to `forEach`, `map`, `where` and the '
            'like, or in a method such a loop calls directly. Each element costs a request. Counted `for` loops, '
            '`while` and `do` are not checked, since they are mostly retries, polling, paging and batching. Fix: '
            'fetch them in one request, or cache by key.',
        '`insecure-http` (error): a base URL starting with `http://`. Hosts used while developing are left to '
            '`dev-host`: `localhost`, `127.x`, the emulator addresses `10.0.2.2` and `10.0.3.2`, private '
            'network addresses and `.local` names. Fix: use `https://`.',
        '`dev-host` (warning): a base URL whose host looks like it is not production: the local hosts above, '
            'ngrok tunnels, and hosts with a label such as `staging`, `dev`, `test`, `qa`, `uat` or `sandbox`, '
            'alone or joined with a dash (`api-dev.example.com`). The top-level domain is not read, so '
            '`api.example.dev` is fine. Fix: pick the host per build flavor or with `--dart-define`.',
        '`secret-in-url` (error): a query parameter named `key`, `api_key`, `apikey`, `token`, `access_token`, '
            '`secret`, `client_secret`, `password` or similar, in a URL string, a `Uri` built with '
            '`queryParameters`, or Dio\'s `queryParameters:`. URLs end up in server and proxy logs. Fix: send '
            'it in a header.',
        '`duplicate-call` (info): the same method and URL sent from three or more places. Fix: send it from '
            'one repository method.',
      ]),
      DocGuide('Silencing and exit codes', [
        'Put `// api_atlas: ignore` at the end of the line, or on the line above, to leave that call out. For '
            '`call-in-build` and `call-in-loop` found a call or more away, the comment can go on the line in '
            '`build` or in the loop instead. For `insecure-http` and `dev-host`, every call to the base URL has '
            'to be silenced.',
        '`--fail-on` sets how severe a finding has to be to fail the run: `error` (the default), `warning` or '
            '`info`. The example above is from the `test/fixtures/lint` package in the repository.',
        'The `--json` output is described by the JSON Schema in '
            '[`doc/schemas/lint.schema.json`](https://github.com/olildu/api_atlas/blob/main/doc/schemas/lint.schema.json).',
      ]),
      DocGuide('Other formats', [
        '`--md` (or `--format md`) prints a table for a pull request comment. `--format github` prints one '
            'GitHub Actions annotation per finding, so it shows on the line in the pull request: errors as '
            '`::error`, warnings as `::warning` and info as `::notice`, for example '
            '`::warning file=app/lib/sync.dart,line=5,col=11,title=api_atlas call-in-loop::GET /v1/products/{id} '
            'is sent once per element of a loop.`',
        'Annotation paths are relative to the git checkout holding the project, as GitHub expects, so '
            '`api_atlas lint app --format github` points at `app/lib/...`. Run it from a step with '
            '`api_atlas lint --format github --fail-on warning`; the exit code is the same in every format.',
      ]),
    ],
  );

  @override
  void printUsage() => console.out.writeln(usage);

  @override
  Future<int> run() async {
    final results = argResults!;
    final path = switch (results.rest) {
      [] => '.',
      [final path] => path,
      _ => usageException('Give at most one path.'),
    };
    final format = outputFormat(results, usageException);
    final output = results.option('output');
    final failOn = Severity.values.byName(results.option('fail-on')!);

    final inventory = await scanner(path, callerDepth: buildDepth);
    final findings = lint(inventory);
    final text = switch (format) {
      OutputFormat.json => renderLintJson(inventory.root, findings),
      OutputFormat.md => renderLintMarkdown(findings),
      OutputFormat.github => renderLintGithub(findings, prefix: githubPrefix(inventory.root)),
      OutputFormat.text => renderLintText(
        findings,
        style: Style(color: output == null && console.color, width: console.width),
      ),
    };
    if (output == null) {
      console.out.write(text);
    } else {
      await File(output).writeAsString(text);
    }
    if (console.errIsTerminal && (output != null || format != OutputFormat.text)) {
      console.err.writeln(lintSummaryLine(findings));
    }
    return findings.any((f) => f.severity.index <= failOn.index) ? 1 : 0;
  }
}
