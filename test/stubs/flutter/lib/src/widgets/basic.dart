import 'framework.dart';

class Text extends StatelessWidget {
  const Text(this.data, {super.key});

  final String data;

  @override
  Widget build(BuildContext context) => this;
}

class TextButton extends StatelessWidget {
  const TextButton({required this.onPressed, required this.child, super.key});

  final void Function()? onPressed;
  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

class Column extends StatelessWidget {
  const Column({this.children = const [], super.key});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => this;
}

class FutureBuilder<T> extends StatelessWidget {
  const FutureBuilder({required this.future, required this.builder, super.key});

  final Future<T>? future;
  final Widget Function(BuildContext context, Object? snapshot) builder;

  @override
  Widget build(BuildContext context) => builder(context, null);
}
