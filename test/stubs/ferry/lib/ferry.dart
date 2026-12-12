abstract class OperationRequest {}

class Client {
  Stream<Object?> request(OperationRequest request) => const Stream.empty();
}
