import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';

import '../out/privacy.dart';
import '../out/style.dart';
import '../privacy/privacy.dart';
import 'console.dart';
import 'docs.dart';
import 'runner.dart';

enum _Format { text, json, markdown }

class PrivacyCommand extends Command<int> implements Documented {
  PrivacyCommand(this.console, this.scanner, this.loader) {
    argParser
      ..addFlag('json', negatable: false, help: 'Print JSON (versioned schema).')
      ..addFlag('md', negatable: false, help: 'Print a Markdown report to work from while filling in the store forms.')
      ..addOption('output', abbr: 'o', valueHelp: 'file', help: 'Write to a file instead of stdout.');
  }

  final Console console;
  final Scanner scanner;
  final WorkspaceLoader loader;

  @override
  String get name => 'privacy';

  @override
  String get description => 'List the hosts an app talks to and the SDKs in it that collect data.';

  @override
  String get invocation => '${runner!.executableName} $name [path]';

  @override
  CommandDocs get docs => const CommandDocs(
    title: 'Start on the store privacy forms',
    plain:
        'Lists every host the app sends requests to, split into first-party and third-party with the vendor '
        'where it is known, and the packages in the app that are known to collect data.',
    why:
        "Use it as a starting point for Google Play's Data safety form and Apple's App Privacy details, or to "
        'see which outside services an app reaches before a release. It is not legal advice and not complete: '
        'it only sees what the Dart code sends.',
    example: 'api_atlas privacy',
    exampleOutput: '''
example  1 third-party and 0 first-party host, 0 SDKs known to collect data

Third-party hosts  1
  api.example.com  unknown vendor  2 calls  GET POST
    orders_api.dart:18, orders_api.dart:20

A starting point for the store privacy forms, not legal advice. --md for a report.''',
    exitCodes: {0: 'The scan finished, whatever it found.'},
    guides: [
      DocGuide('First and third party', [
        'A host is first-party when it is listed in `first_party_hosts` in `api_atlas.yaml`, which also covers '
            'its subdomains, or when the code never names it: a call whose base URL is set at runtime, such as '
            "`{baseUrl}`, goes to whatever backend the app is configured with, and that is taken to be the app's "
            'own. GraphQL operations without a known endpoint count the same way.',
        'Every other host is third-party. Its vendor comes from a built-in table of domains (Firebase, Sentry, '
            'Stripe, Mixpanel and others); a host the table doesn\'t know is listed with an unknown vendor. Hosts '
            'in `exclude_hosts` are listed too, without calls, since the scan leaves their calls out. Calls '
            'through the Supabase, Firestore and Cloud Functions SDKs are listed under those names, as Supabase '
            'and Google (Firebase).',
        'Each host shows its methods and where it is called from. `--md` and `--json` list every call. The '
            'output above is from the `example/` app, which has no `api_atlas.yaml`: with '
            '`first_party_hosts: [example.com]` its host would be listed as first-party.',
      ]),
      DocGuide('SDKs', [
        'Packages are read from the pubspecs of the scanned packages and the resolved '
            '`.dart_tool/package_config.json`. Packages listed under `dependencies:` come first, with the package '
            'that lists them; known packages resolved only through another dependency follow, marked as pulled '
            'in by other packages. Dev dependencies are skipped, since they don\'t ship.',
        'Each known package has a vendor and what it usually collects, such as app interactions, crash logs, '
            'device IDs, the advertising ID or location. Plugins that read data on the device, like `geolocator` '
            'or `device_info_plus`, are listed with `on device`: the data only leaves the phone if the app sends it.',
      ]),
      DocGuide('Formats', [
        '`--md` writes a report to work from: a table per third-party host with every call, the SDKs, the '
            'first-party hosts and a short checklist of what a scan cannot answer. `--json` has the same content '
            'under a `schema` number, described by the JSON Schema in '
            '[`doc/schemas/privacy.schema.json`](https://github.com/olildu/api_atlas/blob/main/doc/schemas/privacy.schema.json).',
      ]),
    ],
  );

  @override
  void printUsage() => console.out.writeln(usage);

  @override
  Future<int> run() async {
    final results = argResults!;
    final format = switch ((results.flag('json'), results.flag('md'))) {
      (true, true) => usageException('Use only one of --json and --md.'),
      (true, false) => _Format.json,
      (false, true) => _Format.markdown,
      (false, false) => _Format.text,
    };
    final path = switch (results.rest) {
      [] => '.',
      [final path] => path,
      _ => usageException('Give at most one path.'),
    };
    final output = results.option('output');

    final workspace = await loader(path);
    final report = privacyReport(await scanner(path), workspace);
    final text = switch (format) {
      _Format.text =>
        output == null && console.outIsTerminal
            ? renderPrivacy(
                report,
                style: Style(color: console.color, width: console.width),
              )
            : renderPrivacy(report),
      _Format.json => '${const JsonEncoder.withIndent('  ').convert(report.toJson())}\n',
      _Format.markdown => renderPrivacyMarkdown(report),
    };

    if (output == null) {
      console.out.write(text);
    } else {
      await File(output).writeAsString(text);
    }
    return 0;
  }
}
