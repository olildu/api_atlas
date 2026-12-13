import 'package:cloud_functions/cloud_functions.dart';

Future<Object?> sendInvite(String email) =>
    FirebaseFunctions.instance.httpsCallable('sendInvite').call({'email': email});

Future<Object?> regional() => FirebaseFunctions.instanceFor(region: 'europe-west1').httpsCallable('report').call();
