import 'package:args/args.dart';
import 'package:args/command_runner.dart';

import '../cache/scan_cache.dart';
import '../diff/base_ref.dart';
import '../inventory/inventory.dart';
import '../scan.dart';
import '../version.dart';
import '../workspace/loader.dart';
import '../workspace/workspace.dart';
import 'check_command.dart';
import 'console.dart';
import 'diff_command.dart';
import 'export_command.dart';
import 'lint_command.dart';
import 'list_command.dart';
import 'mcp_command.dart';
import 'privacy_command.dart';
import 'screens_command.dart';
import 'usage_command.dart';

/// Builds the inventory for the workspace at a path.
typedef Scanner = Future<Inventory> Function(String path);

/// Builds the inventory and the call graph up to [callerDepth] calls above
/// each request, for commands that ask what leads to a call.
typedef CallerScanner = Future<Inventory> Function(String path, {required int callerDepth});

/// Finds the packages and settings of the workspace at a path.
typedef WorkspaceLoader = Future<Workspace> Function(String path);

/// Scans the workspace at [path], reading the scan back from the disk cache
/// when nothing changed since it was saved.
Future<Inventory> scanPath(String path, {void Function(String status)? onProgress, int callerDepth = 0}) async =>
    scan(await loadWorkspace(path), onProgress: onProgress, callerDepth: callerDepth, cache: ScanCache.standard());

class AtlasRunner extends CommandRunner<int> {
  AtlasRunner({
    Console? console,
    Scanner? scanner,
    RefScanner? refScanner,
    CallerScanner? callerScanner,
    WorkspaceLoader? loader,
  }) : console = console ?? Console.io(),
       super('api_atlas', 'Lists every backend call a Flutter or Dart app makes, by reading its source.') {
    final status = this.console.status;
    scanner ??= (path) async {
      try {
        return await scanPath(path, onProgress: status.update);
      } finally {
        status.clear();
      }
    };
    refScanner ??= (path, ref) async {
      try {
        return await scanAtRef(path, ref, onProgress: (s) => status.update('$s at $ref'));
      } finally {
        status.clear();
      }
    };
    callerScanner ??= (path, {required callerDepth}) async {
      try {
        return await scanPath(path, onProgress: status.update, callerDepth: callerDepth);
      } finally {
        status.clear();
      }
    };
    argParser
      ..addFlag('version', negatable: false, help: 'Print the version.')
      ..addFlag('verbose', abbr: 'v', negatable: false, help: 'Show stack traces for internal errors.');
    addCommand(ListCommand(this.console, scanner));
    addCommand(CheckCommand(this.console, scanner));
    addCommand(DiffCommand(this.console, scanner, refScanner));
    addCommand(UsageCommand(this.console, scanner, refScanner));
    addCommand(ScreensCommand(this.console, callerScanner));
    addCommand(LintCommand(this.console, callerScanner));
    addCommand(PrivacyCommand(this.console, scanner, loader ?? loadWorkspace));
    addCommand(ExportCommand(this.console, scanner));
    addCommand(McpCommand());
  }

  final Console console;

  @override
  void printUsage() => console.out.writeln(usage);

  /// Runs [args] and returns the exit code. Errors are reported on stderr.
  @override
  Future<int> run(Iterable<String> args) async {
    try {
      return await super.run(args) ?? 0;
    } on UsageException catch (e) {
      console.err.writeln(e);
      return 64;
    }
  }

  @override
  Future<int?> runCommand(ArgResults topLevelResults) async {
    if (topLevelResults.flag('version')) {
      console.out.writeln(packageVersion);
      return 0;
    }
    try {
      return await super.runCommand(topLevelResults);
    } on UsageException {
      rethrow;
    } on WorkspaceException catch (e) {
      console.err.writeln(e.message);
      return 66;
    } catch (e, stack) {
      console.err.writeln('api_atlas: internal error: $e');
      if (topLevelResults.flag('verbose')) console.err.writeln(stack);
      return 70;
    }
  }
}
