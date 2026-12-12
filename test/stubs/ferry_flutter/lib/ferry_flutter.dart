import 'package:ferry/ferry.dart';

class Operation {
  const Operation({required this.client, required this.operationRequest, required this.builder});

  final Client client;
  final OperationRequest operationRequest;
  final Object Function(Object? response) builder;
}
