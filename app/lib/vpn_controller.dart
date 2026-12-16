import 'package:flutter/services.dart';

class VpnStats {
  final bool running;
  final int blocked;
  final int total;
  final bool accessibility;
  final int skipped;
  final bool helperInstalled;
  const VpnStats(this.running, this.blocked, this.total,
      {this.accessibility = false,
      this.skipped = 0,
      this.helperInstalled = false});
}

class VpnController {
  static const _ch = MethodChannel('adblock/vpn');

  /// Menampilkan dialog izin VPN (sekali) lalu menjalankan service.
  static Future<bool> start() async =>
      await _ch.invokeMethod<bool>('start') ?? false;

  static Future<void> stop() => _ch.invokeMethod('stop');

  /// Memasang helper root (sekali) agar toggle berikutnya tanpa dialog admin.
  static Future<bool> installHelper() async =>
      await _ch.invokeMethod<bool>('installHelper') ?? false;

  /// Membuka pengaturan Aksesibilitas untuk mengaktifkan Auto-skip (Android).
  static Future<void> openAccessibility() =>
      _ch.invokeMethod('openAccessibility');

  static Future<VpnStats> stats() async {
    final m = await _ch.invokeMapMethod<String, dynamic>('stats');
    return VpnStats(
      m?['running'] == true,
      (m?['blocked'] as int?) ?? 0,
      (m?['total'] as int?) ?? 0,
      accessibility: m?['accessibility'] == true,
      skipped: (m?['skipped'] as int?) ?? 0,
      helperInstalled: m?['helperInstalled'] == true,
    );
  }
}
