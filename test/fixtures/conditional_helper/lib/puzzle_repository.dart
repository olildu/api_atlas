import 'dart:convert';

import 'puzzle_client.dart';

class PuzzleRepository {
  PuzzleRepository(this._client);

  final PuzzleClient _client;

  Future<Map<String, dynamic>> daily() async {
    final response = await _client.get(Uri(path: '/api/puzzle/daily'));
    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  Future<void> submitSolution(String puzzleId, {required bool win}) async {
    await _client.post(Uri(path: '/api/puzzle/$puzzleId/round'), body: {'win': '$win'});
  }
}
