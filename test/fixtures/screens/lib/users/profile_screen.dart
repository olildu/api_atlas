import 'package:flutter/widgets.dart';

import 'user_service.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen(this.users, {super.key});

  final UserService users;

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  @override
  void initState() {
    super.initState();
    _refresh();
  }

  void _refresh() => widget.users.me();

  @override
  Widget build(BuildContext context) => Column(children: [
        FutureBuilder(future: widget.users.avatar(), builder: (context, snapshot) => const Text('')),
        TextButton(onPressed: _refresh, child: const Text('Reload')),
      ]);
}
