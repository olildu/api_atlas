import 'dart:io';

import 'package:api_atlas/src/cli/runner.dart';

Future<void> main(List<String> args) async {
  exitCode = await AtlasRunner().run(args);
}
