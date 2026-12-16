import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

// E2E probe untuk alur macOS: installHelper -> start -> stats -> stop -> stats.
// Membuktikan toggle bekerja tanpa dialog admin setelah helper terpasang.
const ch = MethodChannel('adblock/vpn');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    final installed = await ch.invokeMethod<bool>('installHelper');
    debugPrint('PROBE_INSTALL=$installed');

    final ok = await ch.invokeMethod<bool>('start');
    debugPrint('PROBE_START=$ok');
    final s1 = await ch.invokeMapMethod<String, dynamic>('stats');
    debugPrint('PROBE_STATS_ON=$s1');

    await Future<void>.delayed(const Duration(seconds: 1));

    // stop kedua kali harus jalan tanpa dialog admin (sudoers NOPASSWD)
    await ch.invokeMethod('stop');
    final s2 = await ch.invokeMapMethod<String, dynamic>('stats');
    debugPrint('PROBE_STATS_OFF=$s2');

    final again = await ch.invokeMethod<bool>('start');
    debugPrint('PROBE_RESTART=$again');
    final s3 = await ch.invokeMapMethod<String, dynamic>('stats');
    debugPrint('PROBE_STATS_ON2=$s3');
    await ch.invokeMethod('stop');
  } catch (e) {
    debugPrint('PROBE_FAIL=$e');
  }
  exit(0);
}
