import 'package:flutter/widgets.dart';

class Provider<T> extends StatelessWidget {
  const Provider({required this.create, this.child, super.key}) : value = null;

  const Provider.value({required T this.value, this.child, super.key}) : create = null;

  final T Function(BuildContext context)? create;
  final T? value;
  final Widget? child;

  static T of<T>(BuildContext context, {bool listen = true}) => throw UnimplementedError();

  @override
  Widget build(BuildContext context) => child ?? this;
}

class MultiProvider extends StatelessWidget {
  const MultiProvider({required this.providers, required this.child, super.key});

  final List<Widget> providers;
  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

extension ReadContext on BuildContext {
  T read<T>() => throw UnimplementedError();
}

extension WatchContext on BuildContext {
  T watch<T>() => throw UnimplementedError();
}
