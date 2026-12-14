import 'dart:io';
import 'dart:typed_data';

class WolService {
  static String normalizeMac(String mac) {
    final raw = mac.replaceAll(RegExp(r'[^0-9A-Fa-f]'), '').toUpperCase();
    if (raw.length != 12) {
      throw const FormatException('Geçersiz MAC adresi (örn. AA:BB:CC:DD:EE:FF)');
    }
    return List.generate(6, (i) => raw.substring(i * 2, i * 2 + 2)).join(':');
  }

  /// Sends a native UDP Wake-on-LAN / WoWLAN Magic Packet on the local network.
  static Future<String> sendMagicPacket(
    String mac, {
    String broadcast = '255.255.255.255',
    int port = 9,
  }) async {
    final norm = normalizeMac(mac);
    final hex = norm.replaceAll(':', '');
    final macBytes = Uint8List(6);
    for (int i = 0; i < 6; i++) {
      macBytes[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
    }

    final packet = Uint8List(102);
    for (int i = 0; i < 6; i++) {
      packet[i] = 0xFF;
    }
    for (int i = 0; i < 16; i++) {
      packet.setRange(6 + i * 6, 12 + i * 6, macBytes);
    }

    final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    try {
      socket.broadcastEnabled = true;
      socket.send(packet, InternetAddress(broadcast), port);
    } finally {
      socket.close();
    }
    return norm;
  }
}
