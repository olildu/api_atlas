// Declared where Flutter declares them, so the library URI is the same.
abstract class BuildContext {}

abstract class Widget {
  const Widget({this.key});

  final Object? key;
}

abstract class StatelessWidget extends Widget {
  const StatelessWidget({super.key});

  Widget build(BuildContext context);
}

abstract class StatefulWidget extends Widget {
  const StatefulWidget({super.key});

  State createState();
}

abstract class State<T extends StatefulWidget> {
  late T widget;
  late BuildContext context;

  void initState() {}

  void setState(void Function() fn) => fn();

  Widget build(BuildContext context);
}
