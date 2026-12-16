import 'dart:async';
import 'package:flutter/material.dart';
import 'vpn_controller.dart';

void main() => runApp(const App());

class App extends StatelessWidget {
  const App({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'AdBlock DNS',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(colorSchemeSeed: Colors.teal, useMaterial3: true),
        darkTheme: ThemeData(
            colorSchemeSeed: Colors.teal,
            brightness: Brightness.dark,
            useMaterial3: true),
        home: const HomePage(),
      );
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  VpnStats _stats = const VpnStats(false, 0, 0);
  bool _busy = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _refresh();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _refresh());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    try {
      final s = await VpnController.stats();
      if (mounted) setState(() => _stats = s);
    } catch (_) {}
  }

  Future<void> _toggle() async {
    setState(() => _busy = true);
    try {
      if (_stats.running) {
        await VpnController.stop();
      } else {
        final ok = await VpnController.start();
        if (!ok && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
                content: Text('Gagal: izin admin ditolak / helper gagal')),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e')),
        );
      }
    } finally {
      await Future.delayed(const Duration(milliseconds: 600));
      await _refresh();
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Pasang helper root sekali: toggle berikutnya tidak minta password lagi.
  Future<void> _installHelper() async {
    setState(() => _busy = true);
    try {
      final ok = await VpnController.installHelper();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(ok
                ? 'Helper terpasang: toggle tanpa dialog admin'
                : 'Instalasi helper dibatalkan'),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e')),
        );
      }
    } finally {
      await _refresh();
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final on = _stats.running;
    final cs = Theme.of(context).colorScheme;
    final pct =
        _stats.total == 0 ? 0 : (_stats.blocked * 100 / _stats.total).round();

    return Scaffold(
      appBar: AppBar(title: const Text('AdBlock DNS')),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            children: [
              const Spacer(),
              GestureDetector(
                onTap: _busy ? null : _toggle,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 300),
                  width: 180,
                  height: 180,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: on ? cs.primary : cs.surfaceContainerHighest,
                    boxShadow: on
                        ? [
                            BoxShadow(
                                color: cs.primary.withValues(alpha: .4),
                                blurRadius: 30,
                                spreadRadius: 4)
                          ]
                        : null,
                  ),
                  child: _busy
                      ? const Center(child: CircularProgressIndicator())
                      : Icon(Icons.shield,
                          size: 84,
                          color: on ? cs.onPrimary : cs.onSurfaceVariant),
                ),
              ),
              const SizedBox(height: 24),
              Text(on ? 'Perlindungan AKTIF' : 'Perlindungan MATI',
                  style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 4),
              Text('Ketuk tombol untuk ${on ? "mematikan" : "menyalakan"}',
                  style: TextStyle(color: cs.onSurfaceVariant)),
              const Spacer(),
              Row(
                children: [
                  _StatCard(label: 'Diblokir', value: '${_stats.blocked}'),
                  const SizedBox(width: 12),
                  _StatCard(label: 'Entry hosts', value: '${_stats.total}'),
                  const SizedBox(width: 12),
                  _StatCard(label: 'Persen', value: '$pct%'),
                ],
              ),
              const SizedBox(height: 16),
              if (!_stats.helperInstalled) ...[
                FilledButton.tonal(
                  onPressed: _busy ? null : _installHelper,
                  child: const Text('Pasang helper (sekali, tanpa admin lagi)'),
                ),
                const SizedBox(height: 8),
              ] else
                Text('Helper terpasang: toggle tanpa dialog admin',
                    style: TextStyle(
                        color: cs.onSurfaceVariant, fontSize: 12)),
              const SizedBox(height: 8),
              Text(
                'macOS: blokir via /etc/hosts. Iklan dalam video (mis. YouTube) tidak bisa diblokir lewat DNS.',
                textAlign: TextAlign.center,
                style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StatCard extends StatelessWidget {
  final String label;
  final String value;
  const _StatCard({required this.label, required this.value});

  @override
  Widget build(BuildContext context) => Expanded(
        child: Card(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Column(
              children: [
                Text(value,
                    style: Theme.of(context)
                        .textTheme
                        .headlineSmall
                        ?.copyWith(fontWeight: FontWeight.bold)),
                const SizedBox(height: 4),
                Text(label, style: const TextStyle(fontSize: 12)),
              ],
            ),
          ),
        ),
      );
}
