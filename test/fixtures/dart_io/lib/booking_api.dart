// dart:io HttpClient: *Url methods, host/port/path methods and openUrl.
import 'dart:convert';
import 'dart:io';

class BookingApi {
  BookingApi({this.host = 'localhost', this.port = 8080});

  final String host;
  final int port;

  Future<bool> isHealthy() async {
    final request = await HttpClient().getUrl(Uri.parse('http://localhost:8080/health'));
    final response = await request.close();
    return response.statusCode == 200;
  }

  Future<void> createBooking(Map<String, Object?> booking) async {
    final client = HttpClient();
    try {
      final request = await client.post(host, port, '/booking');
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(booking));
      await request.close();
    } finally {
      client.close();
    }
  }

  Future<void> renameBooking(int id, String name) async {
    final client = HttpClient();
    try {
      final request = await client.openUrl('PATCH', Uri.http('$host:$port', '/booking/$id'));
      request.write(jsonEncode({'name': name}));
      await request.close();
    } finally {
      client.close();
    }
  }
}
