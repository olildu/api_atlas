import 'dart:io';

import 'package:args/command_runner.dart';

import '../out/style.dart';
import '../screens/screens.dart';
import 'console.dart';
import 'docs.dart';
import 'runner.dart';

class ScreensCommand extends Command<int> implements Documented {
  ScreensCommand(this.console, this.scanner) {
    argParser
      ..addFlag('json', negatable: false, help: 'Print JSON (versioned schema).')
      ..addOption('output', abbr: 'o', valueHelp: 'file', help: 'Write to a file instead of stdout.');
  }

  final Console console;
  final CallerScanner scanner;

  @override
  String get name => 'screens';

  @override
  String get description => 'Show which screens lead to which backend calls.';

  @override
  String get invocation => '${runner!.executableName} $name [path]';

  @override
  CommandDocs get docs => const CommandDocs(
    title: 'See which screens make which calls',
    plain:
        'Follows each backend call up through the code that calls it, to the widgets it starts from, and '
        'lists the calls under each widget.',
    why:
        'Use it to see what a screen costs in requests before changing it, to find the screens an endpoint '
        'change affects, or to tell QA which screens to test after a backend release.',
    example: 'api_atlas screens test/fixtures/screens',
    exampleOutput: '''
screens  6 calls · 2 screens

OrdersScreen  orders/orders_screen.dart  2
  GET     https://api.example.com/v1/orders           orders/order_repository.dart:15  OrdersBloc > OrdersBloc._onLoad > HttpOrderRepository.all
  DELETE  https://api.example.com/v1/orders/{id}      orders/order_repository.dart:18  OrdersBloc > HttpOrderRepository.cancel

ProfileScreen  users/profile_screen.dart  2
  GET     https://api.example.com/v1/users/me         users/user_service.dart:8        _refresh > UserService.me
  GET     https://api.example.com/v1/users/me/avatar  users/user_service.dart:10       build > UserService.avatar

ProductsCubit  Bloc, no widget found  1
  GET     https://api.example.com/v1/products         products/products_cubit.dart:11

No screen found  1
  GET     https://api.example.com/v1/health           health.dart:3                    ping

Scanned 14 files in 0.8 s.''',
    exitCodes: {0: 'The scan finished, whatever it found.'},
    guides: [
      DocGuide('How calls are traced to screens', [
        'Each call is followed up from the member that sends it to every member that calls that one, and so '
            'on, until a widget is reached: a class extending `Widget`, or a `State`, which is reported as its '
            'widget. That widget is the screen. A call can be listed under several screens, and the line after '
            "each call shows the way there, starting with the widget's own member (`build`, `initState`, a "
            'handler). The output above is from the `test/fixtures/screens` package in the repository.',
        'What counts as a call: method and function calls, constructor calls, and methods passed on without '
            'being called, such as `onPressed: _refresh` or `on<LoadOrders>(_onLoad)`. A call to a method that '
            'subclasses override, such as a repository interface, counts as a call to each override. A call in '
            "a field initializer counts as made by the field's class.",
        'Not followed: callbacks passed in from elsewhere (`widget.onSave()`), calls through a function stored in '
            'a variable, streams, navigation, and dependency injection by string key. Calls more than 12 steps '
            'from any widget, or only reached through code that is not in the scanned packages, end up under '
            '`No screen found`.',
      ]),
      DocGuide('Blocs and Cubits', [
        "`bloc.add(LoadOrders())` and `on<LoadOrders>(_onLoad)` don't call the handler, so a Bloc's handlers "
            'would otherwise lead nowhere. When the walk reaches a Bloc or Cubit member that nothing calls, or '
            "the Bloc's constructor where handlers are registered, every widget that names the Bloc's type "
            'counts as a screen for the call: `context.read<OrdersBloc>()`, `BlocProvider<OrdersBloc>`, '
            '`BlocBuilder<OrdersBloc, OrdersState>`, or a field of that type. A widget that names the Bloc but '
            'never sends the event is listed too.',
        'Cubit methods called directly from a widget are followed like any other call. A Bloc or Cubit that no '
            'widget names is listed under its own name, marked `Bloc, no widget found`.',
      ]),
      DocGuide('Speed and output', [
        'The usual scan resolves only the files that touch an HTTP client. This command also resolves the '
            'files that name a member on the way up, a few rounds at a time, so it takes longer than `list` '
            'on a large app.',
        '`--json` prints each screen with its file and calls; each call has the fields `list --json` gives it '
            'plus `through`, the members from the screen down to the call. Calls that reach no screen are under '
            '`unreached`. The JSON Schema is in [`doc/schemas/screens.schema.json`](https://github.com/olildu/api_atlas/blob/main/doc/schemas/screens.schema.json).',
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
    final output = results.option('output');

    final inventory = await scanner(path, callerDepth: screenDepth);
    final report = findScreens(inventory);
    final text = results.flag('json')
        ? renderScreensJson(report)
        : renderScreens(
            report,
            style: output == null && console.outIsTerminal
                ? Style(color: console.color, width: console.width)
                : const Style(width: 1 << 16),
          );
    if (output == null) {
      console.out.write(text);
    } else {
      await File(output).writeAsString(text);
    }
    return 0;
  }
}
