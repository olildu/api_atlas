import 'dart:io';

import 'package:api_atlas/src/prefilter/token_index.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory tmp;

  setUp(() => tmp = Directory.systemTemp.createTempSync('api_atlas_tokens_'));
  tearDown(() => tmp.deleteSync(recursive: true));

  String write(String name, String contents) {
    final file = File(p.join(tmp.path, name))..writeAsStringSync(contents);
    return file.path;
  }

  test('seeds files that import a client, name its type or name a ferry request', () {
    final imports = write('imports.dart', "import 'package:dio/dio.dart';");
    final typed = write('typed.dart', 'late final Dio api;');
    final ferry = write('ferry.dart', 'Future<void> load() => client.request(GGetUserReq()).first;');
    final plain = write('plain.dart', 'class GraphRequest {}\nfinal GPS = 1;');
    expect(TokenIndex([imports, typed, ferry, plain]).seeds(), {imports, typed, ferry});
  });
}
