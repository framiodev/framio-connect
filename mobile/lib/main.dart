import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'services/framio_api.dart';
import 'services/update_service.dart';
import 'services/wol_service.dart';

void main() => runApp(const FramioMobileApp());

class FramioMobileApp extends StatelessWidget {
  const FramioMobileApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Framio Connect',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF0B1020),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF3B7BFF),
          secondary: Color(0xFF2BE6D2),
          surface: Color(0xFF131A2E),
        ),
        cardTheme: CardThemeData(
          color: const Color(0xFF131A2E),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
          ),
        ),
      ),
      home: const HomePage(),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  List<PcProfile> _pcs = [];
  UpdateInfo? _update;

  @override
  void initState() {
    super.initState();
    _load();
    _checkUpdate(silent: true);
  }

  Future<void> _checkUpdate({bool silent = false}) async {
    try {
      final info = await UpdateService.check();
      if (!mounted) return;
      setState(() => _update = info);
      if (!silent) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(info != null ? 'Yeni sürüm mevcut: ${info.version}' : 'Uygulama güncel (v${UpdateService.currentVersion})'),
        ));
      }
    } catch (_) {
      if (!silent && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Güncelleme kontrol edilemedi')));
      }
    }
  }

  Future<void> _openUpdate() async {
    if (_update == null) return;
    final uri = Uri.parse(_update!.downloadUrl);
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Future<void> _load() async {
    final sp = await SharedPreferences.getInstance();
    final raw = sp.getString('framio_pcs');
    if (raw != null) {
      final list = (jsonDecode(raw) as List).map((e) => PcProfile.fromJson(e)).toList();
      setState(() => _pcs = list);
    }
  }

  Future<void> _save() async {
    final sp = await SharedPreferences.getInstance();
    await sp.setString('framio_pcs', jsonEncode(_pcs.map((e) => e.toJson()).toList()));
  }

  void _addOrEdit([PcProfile? existing]) {
    final nameCtrl = TextEditingController(text: existing?.name ?? 'Ev PC');
    final hostCtrl = TextEditingController(
      text: existing?.host ?? 'https://framio-connect-relay.framioconnect.workers.dev',
    );
    final idCtrl = TextEditingController(text: existing?.deviceId ?? '');
    final pwCtrl = TextEditingController(text: existing?.password ?? '');
    final macCtrl = TextEditingController(text: existing?.mac ?? '');
    String mode = existing?.mode ?? 'relay';

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF131A2E),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => Padding(
          padding: EdgeInsets.only(
            left: 16, right: 16, top: 20, bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(existing == null ? 'Bilgisayar Ekle' : 'Bilgisayarı Düzenle',
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                const SizedBox(height: 12),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'relay', label: Text('İnternet (Relay)')),
                    ButtonSegment(value: 'lan', label: Text('Yerel Ağ (LAN)')),
                  ],
                  selected: {mode},
                  onSelectionChanged: (s) => setS(() => mode = s.first),
                ),
                const SizedBox(height: 12),
                TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'PC Adı')),
                TextField(
                  controller: hostCtrl,
                  decoration: InputDecoration(
                    labelText: mode == 'relay' ? 'Relay Worker URL' : 'PC Adresi (http://192.168.1.x:24805)',
                  ),
                ),
                if (mode == 'relay')
                  TextField(controller: idCtrl, decoration: const InputDecoration(labelText: 'Cihaz ID')),
                TextField(controller: pwCtrl, obscureText: true, decoration: const InputDecoration(labelText: 'Mobil Şifre')),
                TextField(controller: macCtrl, decoration: const InputDecoration(labelText: 'MAC Adresi (LAN WoL için, opsiyonel)')),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: () {
                    final item = PcProfile(
                      id: existing?.id ?? DateTime.now().millisecondsSinceEpoch.toString(),
                      name: nameCtrl.text.trim().isEmpty ? 'PC' : nameCtrl.text.trim(),
                      mode: mode,
                      host: hostCtrl.text.trim(),
                      deviceId: idCtrl.text.replaceAll(' ', '').trim(),
                      password: pwCtrl.text.trim(),
                      mac: macCtrl.text.trim(),
                    );
                    setState(() {
                      if (existing == null) {
                        _pcs.add(item);
                      } else {
                        final idx = _pcs.indexWhere((e) => e.id == existing.id);
                        if (idx >= 0) _pcs[idx] = item;
                      }
                    });
                    _save();
                    Navigator.pop(ctx);
                  },
                  child: const Text('Kaydet'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Framio Connect'),
        backgroundColor: Colors.transparent,
        elevation: 0,
        actions: [
          IconButton(
            tooltip: 'Güncellemeleri denetle',
            icon: Icon(_update != null ? Icons.system_update : Icons.update),
            color: _update != null ? const Color(0xFF2BE6D2) : null,
            onPressed: () => _update != null ? _openUpdate() : _checkUpdate(silent: false),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _addOrEdit(),
        icon: const Icon(Icons.add),
        label: const Text('PC Ekle'),
      ),
      body: Column(
        children: [
          if (_update != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
              child: Card(
                color: const Color(0xFF1A2942),
                child: ListTile(
                  leading: const Icon(Icons.download, color: Color(0xFF2BE6D2)),
                  title: Text('Yeni sürüm ${_update!.version} hazır'),
                  subtitle: const Text('GitHub Releases üzerinden indirmek için dokunun', style: TextStyle(fontSize: 12)),
                  trailing: FilledButton(onPressed: _openUpdate, child: const Text('İndir')),
                ),
              ),
            ),
          Expanded(
            child: _pcs.isEmpty
                ? const Center(
                    child: Text(
                      'Henüz kayıtlı bilgisayar yok.\n"PC Ekle" butonuna basarak başlayın.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Color(0xFF8B96B3)),
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.all(12),
                    itemCount: _pcs.length,
                    itemBuilder: (_, i) {
                      final pc = _pcs[i];
                      return Card(
                        margin: const EdgeInsets.only(bottom: 10),
                        child: ListTile(
                          leading: CircleAvatar(
                            backgroundColor: const Color(0xFF3B7BFF).withValues(alpha: 0.2),
                            child: Icon(pc.mode == 'relay' ? Icons.public : Icons.wifi, color: const Color(0xFF2BE6D2)),
                          ),
                          title: Text(pc.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                          subtitle: Text(pc.mode == 'relay' ? 'İnternet · ID: ${pc.deviceId}' : pc.host,
                              style: const TextStyle(fontSize: 12, color: Color(0xFF8B96B3))),
                          trailing: IconButton(
                            icon: const Icon(Icons.edit_outlined),
                            onPressed: () => _addOrEdit(pc),
                          ),
                          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => PcControlPage(pc: pc))),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class PcControlPage extends StatefulWidget {
  final PcProfile pc;
  const PcControlPage({super.key, required this.pc});

  @override
  State<PcControlPage> createState() => _PcControlPageState();
}

class _PcControlPageState extends State<PcControlPage> with SingleTickerProviderStateMixin {
  late final FramioApi _api;
  late final TabController _tabs;
  String _statusText = 'Kontrol ediliyor...';
  bool _streaming = false;
  bool _uploading = false;
  Timer? _frameTimer;
  Timer? _moveTimer;
  double _dx = 0, _dy = 0;
  Uint8List? _frame;
  final _kbdCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _api = FramioApi(widget.pc);
    _tabs = TabController(length: 4, vsync: this);
    _refresh();
  }

  @override
  void dispose() {
    _frameTimer?.cancel();
    _moveTimer?.cancel();
    _kbdCtrl.dispose();
    _tabs.dispose();
    super.dispose();
  }

  void _queueMove(double dx, double dy) {
    _dx += dx * 2.2;
    _dy += dy * 2.2;
    _moveTimer ??= Timer(const Duration(milliseconds: 60), () {
      _moveTimer = null;
      final ix = _dx.round(), iy = _dy.round();
      _dx = 0;
      _dy = 0;
      if (ix != 0 || iy != 0) _api.sendInput('M $ix $iy');
    });
  }

  Future<void> _pickAndSendFile() async {
    final res = await FilePicker.platform.pickFiles(withData: true);
    if (res == null || res.files.isEmpty) return;
    final f = res.files.first;
    if (f.bytes == null) {
      _snack('Dosya okunamadı');
      return;
    }
    setState(() => _uploading = true);
    try {
      await _api.uploadFile(f.name, f.bytes!);
      _snack('Gönderildi: ${f.name} → Downloads\\Framio');
    } catch (e) {
      _snack('Hata: $e');
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _refresh() async {
    try {
      final st = await _api.getStatus();
      final online = st['online'] == true;
      final p = (st['status']?['power'] ?? {}) as Map;
      final batt = p['battery'] != null ? ' · %${p['battery']}' : '';
      setState(() => _statusText = '${online ? "Çevrimiçi" : "Çevrimdışı"}$batt');
    } catch (e) {
      setState(() => _statusText = 'Bağlanılamadı');
    }
  }

  Future<void> _power(String action) async {
    try {
      await _api.sendPower(action);
      _snack('Komut gönderildi: $action');
    } catch (e) {
      _snack('Hata: $e');
    }
  }

  Future<void> _wolLocal() async {
    if (widget.pc.mac.isEmpty) {
      _snack('Önce PC ayarından MAC adresi ekleyin');
      return;
    }
    try {
      final norm = await WolService.sendMagicPacket(widget.pc.mac);
      _snack('LAN Magic Packet gönderildi: $norm');
    } catch (e) {
      _snack('WoL hatası: $e');
    }
  }

  void _toggleStream() {
    if (_streaming) {
      _frameTimer?.cancel();
      setState(() => _streaming = false);
      return;
    }
    setState(() => _streaming = true);
    _frameTimer = Timer.periodic(const Duration(milliseconds: 180), (_) async {
      try {
        final bytes = await _api.fetchRelayFrame();
        if (bytes != null && mounted) setState(() => _frame = bytes);
      } catch (_) {}
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.pc.name, style: const TextStyle(fontSize: 16)),
            Text(_statusText, style: const TextStyle(fontSize: 12, color: Color(0xFF2BE6D2))),
          ],
        ),
        actions: [IconButton(icon: const Icon(Icons.refresh), onPressed: _refresh)],
        bottom: TabBar(
          controller: _tabs,
          isScrollable: true,
          tabs: const [
            Tab(text: 'Güç'),
            Tab(text: 'Trackpad & Deck'),
            Tab(text: 'Masaüstü'),
            Tab(text: 'Dosya'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabs,
        physics: const NeverScrollableScrollPhysics(),
        children: [
          // 1. POWER & WOL
          ListView(
            padding: const EdgeInsets.all(14),
            children: [
              GridView.count(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                crossAxisCount: 2,
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                childAspectRatio: 1.6,
                children: [
                  _PowerCard(title: 'Uyandır', sub: 'Ekranı anında aç', icon: Icons.wb_sunny, onTap: () => _power('wake')),
                  _PowerCard(title: 'Uzak Bekleme', sub: 'Ekranı kapat, bağlı kal', icon: Icons.bedtime, onTap: () => _power('standby')),
                  _PowerCard(title: 'Kilitle', sub: 'Oturumu kilitle', icon: Icons.lock, onTap: () => _power('lock')),
                  _PowerCard(title: 'Kapat', sub: 'Bilgisayarı kapat', icon: Icons.power_settings_new, danger: true, onTap: () => _power('shutdown')),
                ],
              ),
              const SizedBox(height: 14),
              Card(
                child: ListTile(
                  leading: const Icon(Icons.wifi_tethering, color: Color(0xFF2BE6D2)),
                  title: const Text('Yerel Ağ WoL (UDP Magic Packet)'),
                  subtitle: Text(widget.pc.mac.isEmpty ? 'MAC tanımlı değil' : widget.pc.mac),
                  trailing: FilledButton(onPressed: _wolLocal, child: const Text('Gönder')),
                ),
              ),
            ],
          ),
          // 2. TRACKPAD & STREAM DECK
          ListView(
            padding: const EdgeInsets.all(12),
            children: [
              GestureDetector(
                onPanUpdate: (d) => _queueMove(d.delta.dx, d.delta.dy),
                onTap: () { _api.sendInput('B 1 1'); _api.sendInput('B 1 0'); },
                onDoubleTap: () { _api.sendInput('B 1 1'); _api.sendInput('B 1 0'); _api.sendInput('B 1 1'); _api.sendInput('B 1 0'); },
                child: Container(
                  height: 210,
                  decoration: BoxDecoration(
                    color: const Color(0xFF131A2E),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: const Color(0xFF2BE6D2).withValues(alpha: 0.3)),
                  ),
                  alignment: Alignment.center,
                  child: const Text('Trackpad\nKaydır = Fare · Dokun = Sol Tık', textAlign: TextAlign.center, style: TextStyle(color: Color(0xFF8B96B3))),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(child: OutlinedButton(onPressed: () { _api.sendInput('B 1 1'); _api.sendInput('B 1 0'); }, child: const Text('Sol Tık'))),
                  const SizedBox(width: 8),
                  Expanded(child: OutlinedButton(onPressed: () { _api.sendInput('B 2 1'); _api.sendInput('B 2 0'); }, child: const Text('Sağ Tık'))),
                  const SizedBox(width: 8),
                  OutlinedButton(onPressed: () => _api.sendInput('W 120'), child: const Icon(Icons.arrow_upward, size: 18)),
                  const SizedBox(width: 4),
                  OutlinedButton(onPressed: () => _api.sendInput('W -120'), child: const Icon(Icons.arrow_downward, size: 18)),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(child: TextField(controller: _kbdCtrl, decoration: const InputDecoration(hintText: 'PC\'ye yaz...', isDense: true))),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: () {
                      final txt = _kbdCtrl.text;
                      for (final code in txt.toUpperCase().codeUnits) {
                        if (code >= 32 && code <= 126) {
                          _api.sendInput('K $code 1');
                          _api.sendInput('K $code 0');
                        }
                      }
                      _kbdCtrl.clear();
                    },
                    child: const Text('Yaz'),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              const Text('Stream Deck', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
              const SizedBox(height: 8),
              GridView.count(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                crossAxisCount: 4,
                mainAxisSpacing: 8,
                crossAxisSpacing: 8,
                children: [
                  _DeckBtn(icon: Icons.volume_up, label: 'Ses +', onTap: () => _api.sendMacro('vol_up')),
                  _DeckBtn(icon: Icons.volume_down, label: 'Ses -', onTap: () => _api.sendMacro('vol_down')),
                  _DeckBtn(icon: Icons.volume_off, label: 'Sustur', onTap: () => _api.sendMacro('vol_mute')),
                  _DeckBtn(icon: Icons.play_arrow, label: 'Oynat', onTap: () => _api.sendMacro('media_play')),
                  _DeckBtn(icon: Icons.skip_next, label: 'Sonraki', onTap: () => _api.sendMacro('media_next')),
                  _DeckBtn(icon: Icons.desktop_windows, label: 'Masaüstü', onTap: () => _api.sendMacro('desktop')),
                  _DeckBtn(icon: Icons.swap_horiz, label: 'Alt+Tab', onTap: () => _api.sendMacro('alt_tab')),
                  _DeckBtn(icon: Icons.monitor_heart, label: 'Görev Y.', onTap: () => _api.sendMacro('taskmgr')),
                ],
              ),
            ],
          ),
          // 3. REMOTE DESKTOP WITH PINCH-TO-ZOOM
          Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(8),
                child: Wrap(
                  spacing: 8,
                  children: [
                    FilledButton(onPressed: _toggleStream, child: Text(_streaming ? 'Durdur' : 'Ekranı Başlat')),
                    OutlinedButton(onPressed: () { _api.sendInput('B 2 1'); _api.sendInput('B 2 0'); }, child: const Text('Sağ Tık')),
                    OutlinedButton(onPressed: () { _api.sendInput('K 91 1'); _api.sendInput('K 91 0'); }, child: const Text('Win')),
                    OutlinedButton(onPressed: () { _api.sendInput('K 27 1'); _api.sendInput('K 27 0'); }, child: const Text('Esc')),
                  ],
                ),
              ),
              Expanded(
                child: Center(
                  child: _frame == null
                      ? const Text('Ekranı görmek için "Ekranı Başlat"a dokunun', style: TextStyle(color: Color(0xFF8B96B3)))
                      : InteractiveViewer(
                          minScale: 1.0,
                          maxScale: 4.0,
                          child: LayoutBuilder(
                            builder: (_, c) => GestureDetector(
                              onTapDown: (d) {
                                final rx = (d.localPosition.dx / c.maxWidth).clamp(0.0, 1.0);
                                final ry = (d.localPosition.dy / c.maxHeight).clamp(0.0, 1.0);
                                _api.sendInput('A ${rx.toStringAsFixed(4)} ${ry.toStringAsFixed(4)}');
                                _api.sendInput('B 1 1');
                                _api.sendInput('B 1 0');
                              },
                              child: Image.memory(_frame!, gaplessPlayback: true, fit: BoxFit.contain),
                            ),
                          ),
                        ),
                ),
              ),
            ],
          ),
          // 4. FILE TRANSFER (LAN + INTERNET)
          Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.cloud_upload_outlined, size: 56, color: Color(0xFF2BE6D2)),
                  const SizedBox(height: 12),
                  const Text('PC\'ye Dosya Gönder', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 6),
                  const Text(
                    'Mobil veriden bile evdeki PC\'nin Downloads\\Framio klasörüne dosya gönderebilirsiniz.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Color(0xFF8B96B3)),
                  ),
                  const SizedBox(height: 20),
                  FilledButton.icon(
                    onPressed: _uploading ? null : _pickAndSendFile,
                    icon: _uploading ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.attach_file),
                    label: Text(_uploading ? 'Gönderiliyor...' : 'Dosya Seç ve Gönder'),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DeckBtn extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  const _DeckBtn({required this.icon, required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: const Color(0xFF2BE6D2), size: 22),
            const SizedBox(height: 4),
            Text(label, style: const TextStyle(fontSize: 11), overflow: TextOverflow.ellipsis),
          ],
        ),
      ),
    );
  }
}

class _PowerCard extends StatelessWidget {
  final String title, sub;
  final IconData icon;
  final bool danger;
  final VoidCallback onTap;
  const _PowerCard({required this.title, required this.sub, required this.icon, required this.onTap, this.danger = false});

  @override
  Widget build(BuildContext context) {
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, color: danger ? Colors.redAccent : const Color(0xFF2BE6D2)),
              const SizedBox(height: 8),
              Text(title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
              Text(sub, style: const TextStyle(fontSize: 12, color: Color(0xFF8B96B3))),
            ],
          ),
        ),
      ),
    );
  }
}
