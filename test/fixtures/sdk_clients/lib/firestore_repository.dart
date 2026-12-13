import 'package:cloud_firestore/cloud_firestore.dart';

class UsersRepository {
  final _users = FirebaseFirestore.instance.collection('users');

  Future<Object?> user(String id) => _users.doc(id).get();

  Future<void> create(String id, Map<String, dynamic> data) => _users.doc(id).set(data);

  Future<void> rename(String id, String name) => _users.doc(id).update({'name': name});

  Future<void> remove(String id) => _users.doc(id).delete();

  Future<Object?> add(Map<String, dynamic> data) => _users.add(data);

  Stream<Object?> watch(String id) => _users.doc(id).snapshots();

  Future<Object?> adults() => _users.where('age', isEqualTo: 18).orderBy('name').get();

  Future<Object?> orders(String uid) =>
      FirebaseFirestore.instance.collection('users').doc(uid).collection('orders').get();

  Future<Object?> settings(String uid) => FirebaseFirestore.instance.doc('settings/$uid').get();
}
