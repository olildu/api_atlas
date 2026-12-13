import 'dart:io';

import 'package:api_atlas/api_atlas.dart';
import 'package:api_atlas/src/lint/lint.dart';
import 'package:api_atlas/src/lint/report.dart';
import 'package:api_atlas/src/out/github.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

Finding _finding(Severity severity, {String path = 'lib/api.dart'}) => Finding(
  rule: 'call-in-loop',
  severity: severity,
  location: SourceLocation(path, 12, 5),
  message: 'GET /orders is sent once per element of a loop.',
  fix: 'Cache by key.',
);

void main() {
  test('escapes messages', () {
    expect(escapeData('100% done\r\nnext: a,b'), '100%25 done%0D%0Anext: a,b');
  });

  test('escapes properties, colons and commas too', () {
    expect(escapeProperty('api_atlas: a,b\n50%'), 'api_atlas%3A a%2Cb%0A50%25');
  });

  test('writes properties in order and leaves out missing ones', () {
    expect(
      annotation(AnnotationLevel.warning, 'Sent: twice', title: 'x,y', file: 'lib/a.dart', line: 3, col: 7),
      '::warning file=lib/a.dart,line=3,col=7,title=x%2Cy::Sent: twice',
    );
    expect(annotation(AnnotationLevel.notice, 'Hi'), '::notice::Hi');
  });

  test('maps lint severities to error, warning and notice', () {
    final lines = renderLintGithub([for (final severity in Severity.values) _finding(severity)]).split('\n');
    expect(
      [for (final line in lines.where((l) => l.isNotEmpty)) line.substring(0, line.indexOf(' '))],
      ['::error', '::warning', '::notice'],
    );
    expect(
      lines.first,
      '::error file=lib/api.dart,line=12,col=5,title=api_atlas call-in-loop::'
      'GET /orders is sent once per element of a loop.%0AFix: Cache by key.',
    );
  });

  test('prefixes paths and points nowhere for files from the pub cache', () {
    expect(renderLintGithub([_finding(Severity.error)], prefix: 'app'), contains('file=app/lib/api.dart,'));
    expect(
      renderLintGithub([_finding(Severity.error, path: 'package:http/src/client.dart')]),
      startsWith(
        '::error title=api_atlas call-in-loop::GET /orders is sent once per element of a loop.%0A'
        'Fix: Cache by key. (package:http/src/client.dart:12)',
      ),
    );
  });

  group('githubPrefix', () {
    late Directory dir;
    setUp(() async => dir = await Directory.systemTemp.createTemp('api_atlas_github'));
    tearDown(() => dir.delete(recursive: true));

    test('is the folder from the checkout to the project', () {
      Directory(p.join(dir.path, '.git')).createSync();
      Directory(p.join(dir.path, 'apps', 'shop')).createSync(recursive: true);
      expect(githubPrefix(p.join(dir.path, 'apps', 'shop')), 'apps/shop');
      expect(githubPrefix(dir.path), '');
    });

    test('is empty outside a checkout', () {
      expect(githubPrefix(dir.path), '');
    });
  });
}
