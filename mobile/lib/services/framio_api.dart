import 'dart:convert';
import 'dart:typed_data';
import 'package:http/http.dart' as http;

class PcProfile {
  final String id;
  final String name;
  final String mode; // 'lan' or 'relay'
  final String host; // LAN: http://192.168.1.10:24805 | Relay: https://xxx.workers.dev
  final String deviceId; // Required for relay mode
  final String password;
  final String mac;

  const PcProfile({
    required this.id,
    required this.name,
    required this.mode,
    required this.host,
    required this.deviceId,
    required this.password,
    required this.mac,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'mode': mode,
        'host': host,
        'deviceId': deviceId,
        'password': password,
        'mac': mac,
      };

  factory PcProfile.fromJson(Map<String, dynamic> j) => PcProfile(
        id: j['id'] ?? '',
        name: j['name'] ?? 'PC',
        mode: j['mode'] ?? 'lan',
        host: j['host'] ?? '',
        deviceId: j['deviceId'] ?? '',
        password: j['password'] ?? '',
        mac: j['mac'] ?? '',
      );
}

class FramioApi {
  final PcProfile pc;
  String? _lanToken;

  FramioApi(this.pc);

  String get _base => pc.host.trim().replaceAll(RegExp(r'/+$'), '');

  Future<void> _ensureLanToken() async {
    if (_lanToken != null) return;
    final res = await http
        .post(
          Uri.parse('$_base/api/login'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'password': pc.password}),
        )
        .timeout(const Duration(seconds: 6));
    if (res.statusCode != 200) {
      throw Exception('Giriş başarısız (${res.statusCode})');
    }
    _lanToken = jsonDecode(res.body)['token'];
  }

  Future<Map<String, dynamic>> getStatus() async {
    if (pc.mode == 'relay') {
      final res = await http
          .get(
            Uri.parse('$_base/api/${pc.deviceId}/phone/status'),
            headers: {'X-Framio-Key': pc.password},
          )
          .timeout(const Duration(seconds: 6));
      if (res.statusCode != 200) {
        throw Exception('Relay hatası (${res.statusCode})');
      }
      return jsonDecode(res.body) as Map<String, dynamic>;
    } else {
      await _ensureLanToken();
      final res = await http
          .get(
            Uri.parse('$_base/api/status'),
            headers: {'X-Mobile-Token': _lanToken!},
          )
          .timeout(const Duration(seconds: 6));
      if (res.statusCode != 200) {
        _lanToken = null;
        throw Exception('Bağlantı hatası (${res.statusCode})');
      }
      return {'online': true, 'status': jsonDecode(res.body)};
    }
  }

  Future<void> sendPower(String action) async {
    if (pc.mode == 'relay') {
      final res = await http
          .post(
            Uri.parse('$_base/api/${pc.deviceId}/phone/cmd'),
            headers: {'Content-Type': 'application/json', 'X-Framio-Key': pc.password},
            body: jsonEncode({'type': 'power', 'action': action}),
          )
          .timeout(const Duration(seconds: 6));
      if (res.statusCode != 200) throw Exception('Komut gönderilemedi');
    } else {
      await _ensureLanToken();
      final res = await http
          .post(
            Uri.parse('$_base/api/power'),
            headers: {'Content-Type': 'application/json', 'X-Mobile-Token': _lanToken!},
            body: jsonEncode({'action': action}),
          )
          .timeout(const Duration(seconds: 6));
      if (res.statusCode != 200) throw Exception('Komut gönderilemedi');
    }
  }

  Future<void> sendInput(String cmd) async {
    try {
      if (pc.mode == 'relay') {
        await http.post(
          Uri.parse('$_base/api/${pc.deviceId}/phone/cmd'),
          headers: {'Content-Type': 'application/json', 'X-Framio-Key': pc.password},
          body: jsonEncode({'type': 'input', 'cmd': cmd}),
        );
      } else {
        await _ensureLanToken();
        await http.post(
          Uri.parse('$_base/api/input'),
          headers: {'Content-Type': 'application/json', 'X-Mobile-Token': _lanToken!},
          body: jsonEncode({'cmd': cmd}),
        );
      }
    } catch (_) {}
  }

  Future<void> sendMacro(String name) async {
    if (pc.mode == 'relay') {
      await http.post(
        Uri.parse('$_base/api/${pc.deviceId}/phone/cmd'),
        headers: {'Content-Type': 'application/json', 'X-Framio-Key': pc.password},
        body: jsonEncode({'type': 'macro', 'name': name}),
      );
    } else {
      await _ensureLanToken();
      await http.post(
        Uri.parse('$_base/api/macro'),
        headers: {'Content-Type': 'application/json', 'X-Mobile-Token': _lanToken!},
        body: jsonEncode({'name': name}),
      );
    }
  }

  Future<void> uploadFile(String filename, Uint8List bytes) async {
    final enc = Uri.encodeComponent(filename);
    if (pc.mode == 'relay') {
      final res = await http
          .post(
            Uri.parse('$_base/api/${pc.deviceId}/phone/file?name=$enc'),
            headers: {'X-Framio-Key': pc.password, 'Content-Type': 'application/octet-stream'},
            body: bytes,
          )
          .timeout(const Duration(seconds: 45));
      if (res.statusCode != 200) throw Exception('Dosya gönderilemedi (${res.statusCode})');
    } else {
      await _ensureLanToken();
      final res = await http
          .post(
            Uri.parse('$_base/api/upload?name=$enc'),
            headers: {'X-Mobile-Token': _lanToken!, 'Content-Type': 'application/octet-stream'},
            body: bytes,
          )
          .timeout(const Duration(seconds: 45));
      if (res.statusCode != 200) throw Exception('Dosya gönderilemedi (${res.statusCode})');
    }
  }

  Future<Uint8List?> fetchRelayFrame() async {
    if (pc.mode != 'relay') return null;
    final res = await http
        .get(
          Uri.parse('$_base/api/${pc.deviceId}/phone/frame?k=${Uri.encodeComponent(pc.password)}&_=${DateTime.now().millisecondsSinceEpoch}'),
        )
        .timeout(const Duration(seconds: 5));
    if (res.statusCode == 200 && res.bodyBytes.isNotEmpty) {
      return res.bodyBytes;
    }
    return null;
  }
}
