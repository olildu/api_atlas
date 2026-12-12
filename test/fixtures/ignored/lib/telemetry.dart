// Calls silenced with `// api_atlas: ignore`, on the line or the line above.
import 'package:http/http.dart' as http;

Future<void> report(String event) async {
  // api_atlas: ignore
  await http.post(Uri.parse('https://stats.example.com/events'), body: event);
  await http.get(Uri.parse('https://stats.example.com/ping')); // api_atlas: ignore
  await http.get(Uri.parse('https://api.example.com/config'));
}
