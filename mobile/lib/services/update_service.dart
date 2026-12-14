import 'dart:convert';
import 'package:http/http.dart' as http;

class UpdateInfo {
  final String version;
  final String downloadUrl;
  const UpdateInfo({required this.version, required this.downloadUrl});
}

class UpdateService {
  static const String currentVersion = '2.5.0';
  static const String repo = 'framiodev/framio-connect';

  static List<int> _parse(String v) {
    final clean = v.trim().replaceFirst(RegExp(r'^v'), '').split('-').first;
    return clean.split('.').map((e) => int.tryParse(e) ?? 0).toList();
  }

  static bool isNewer(String remote, String local) {
    final r = _parse(remote);
    final l = _parse(local);
    final len = r.length > l.length ? r.length : l.length;
    for (int i = 0; i < len; i++) {
      final rv = i < r.length ? r[i] : 0;
      final lv = i < l.length ? l[i] : 0;
      if (rv != lv) return rv > lv;
    }
    return false;
  }

  static Future<UpdateInfo?> check() async {
    final res = await http.get(
      Uri.parse('https://api.github.com/repos/$repo/releases/latest'),
      headers: {'Accept': 'application/vnd.github+json', 'User-Agent': 'FramioConnectMobile/$currentVersion'},
    ).timeout(const Duration(seconds: 8));
    if (res.statusCode != 200) return null;
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    final tag = (data['tag_name'] ?? '').toString();
    if (tag.isEmpty || !isNewer(tag, currentVersion)) return null;

    String url = (data['html_url'] ?? 'https://github.com/$repo/releases/latest').toString();
    final assets = (data['assets'] as List?) ?? [];
    for (final a in assets) {
      final name = (a['name'] ?? '').toString().toLowerCase();
      if (name.endsWith('.apk') && a['browser_download_url'] != null) {
        url = a['browser_download_url'].toString();
        break;
      }
    }
    return UpdateInfo(version: tag, downloadUrl: url);
  }
}
