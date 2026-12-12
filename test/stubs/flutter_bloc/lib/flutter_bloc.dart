import 'package:bloc/bloc.dart';
import 'package:flutter/widgets.dart';

export 'package:bloc/bloc.dart';

class BlocProvider<B extends BlocBase<Object?>> extends StatelessWidget {
  const BlocProvider({required this.create, required this.child, super.key});

  final B Function(BuildContext context) create;
  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

class BlocBuilder<B extends BlocBase<S>, S> extends StatelessWidget {
  const BlocBuilder({required this.builder, super.key});

  final Widget Function(BuildContext context, S state) builder;

  @override
  Widget build(BuildContext context) => this;
}

extension ReadContext on BuildContext {
  T read<T>() => throw UnimplementedError();
}
