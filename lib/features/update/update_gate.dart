import 'dart:async';

import 'package:flutter/material.dart';
import '../../core/services/api_client.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../core/services/app_update_service.dart';
import '../../core/services/pending_scan_service.dart';
import '../../shared/app_colors.dart';
import '../../shared/widgets/result_panel.dart';

/// Lapisan di atas seluruh app (dipasang lewat `MaterialApp.builder`).
/// Cek versi saat app dibuka, saat kembali ke depan, dan berkala selama app
/// terbuka, lalu menampilkan
/// ajakan update (opsional) atau layar wajib update.
///
/// Ditaruh sebagai layer Stack, bukan dialog/route, supaya tidak ikut
/// tertutup saat halaman berganti (misal splash → home).
class UpdateGate extends StatefulWidget {
  final Widget child;
  const UpdateGate({super.key, required this.child});

  @override
  State<UpdateGate> createState() => _UpdateGateState();
}

enum _Phase { idle, prompt, downloading, readyToInstall, failed }

class _UpdateGateState extends State<UpdateGate> with WidgetsBindingObserver {
  UpdateCheckResult? _result;
  _Phase _phase = _Phase.idle;
  double? _progress;
  String _source = '';
  String _error = '';
  int _pending = 0;

  /// Versi opsional yang sudah ditunda user; tidak ditawarkan lagi sampai
  /// app dibuka ulang.
  int? _snoozedVersion;

  /// Cek berkala selama app terbuka di layar. Operator sering membiarkan app
  /// terbuka seharian, jadi cek saat dibuka/resume saja tidak cukup.
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    ApiClient.latestBuild.addListener(_onServerBuild);
    _check(ignoreInterval: true);
    _startTimer();
  }

  @override
  void dispose() {
    _timer?.cancel();
    ApiClient.latestBuild.removeListener(_onServerBuild);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Server mengumumkan build lebih baru di respons API: cek sekarang juga,
  /// tanpa menunggu jadwal berkala.
  Future<void> _onServerBuild() async {
    final pkg = await PackageInfo.fromPlatform();
    final installed = int.tryParse(pkg.buildNumber) ?? 0;
    if (ApiClient.latestBuild.value <= installed) return;
    if (_phase == _Phase.downloading) return;
    final shown = _result?.latest?.versionCode;
    if (shown != null && shown >= ApiClient.latestBuild.value) return;
    _check(ignoreInterval: true);
  }

  void _startTimer() {
    _timer?.cancel();
    _timer = Timer.periodic(AppUpdateService.checkInterval, (_) {
      if (_phase != _Phase.downloading) _check(ignoreInterval: true);
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _startTimer();
      if (_phase != _Phase.downloading) _check();
    } else if (state == AppLifecycleState.paused) {
      _timer?.cancel(); // jangan cek di background
    }
  }

  Future<void> _check({bool ignoreInterval = false}) async {
    final result = await AppUpdateService.check(ignoreInterval: ignoreInterval);
    if (!mounted || result == null) return;

    if (result.kind == UpdateKind.none) {
      setState(() {
        _result = null;
        _phase = _Phase.idle;
      });
      return;
    }
    if (result.kind == UpdateKind.optional &&
        result.latest!.versionCode == _snoozedVersion) {
      return;
    }

    final pending = await PendingScanService.count();
    if (!mounted) return;
    setState(() {
      _result = result;
      _pending = pending;
      if (_phase == _Phase.idle) _phase = _Phase.prompt;
    });
  }

  Future<void> _startUpdate() async {
    final latest = _result!.latest!;
    setState(() {
      _phase = _Phase.downloading;
      _progress = 0;
      _error = '';
    });
    try {
      final apk = await AppUpdateService.download(
        latest,
        onProgress: (p, source) {
          if (mounted) {
            setState(() {
              _progress = p;
              _source = source;
            });
          }
        },
      );
      if (!mounted) return;
      setState(() => _phase = _Phase.readyToInstall);
      await AppUpdateService.install(apk);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _phase = _Phase.failed;
        _error = 'Unduhan gagal. Periksa koneksi lalu coba lagi.';
      });
    }
  }

  void _later() {
    setState(() {
      _snoozedVersion = _result?.latest?.versionCode;
      _result = null;
      _phase = _Phase.idle;
    });
  }

  @override
  Widget build(BuildContext context) {
    final result = _result;
    final show = result != null && _phase != _Phase.idle;

    return Stack(
      children: [
        widget.child,
        // Layar penuh agar app tidak bisa dipakai saat update wajib; update
        // opsional bisa ditunda lewat "Nanti".
        if (show)
          Positioned.fill(
            child: _page(context, result, result.kind == UpdateKind.required),
          ),
      ],
    );
  }

  Widget _page(BuildContext context, UpdateCheckResult r, bool required) {
    final latest = r.latest!;
    final padding = MediaQuery.paddingOf(context);
    final notes = latest.releaseNotes ?? '';

    return Material(
      color: Colors.white,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 260 + padding.top,
            padding: EdgeInsets.fromLTRB(24, padding.top, 24, 0),
            decoration: const BoxDecoration(
              color: AppColors.navy,
              borderRadius: BorderRadius.vertical(bottom: Radius.circular(28)),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  width: 80,
                  height: 80,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(22),
                  ),
                  child: const Icon(
                    Icons.download_rounded,
                    color: AppColors.navy,
                    size: 40,
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  required ? 'Update wajib' : 'Versi baru tersedia',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 26,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Terpasang ${r.installedName} → terbaru ${latest.versionName}',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: AppColors.onNavyMuted,
                    fontSize: 15,
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: spaced([
                  if (required)
                    const Text(
                      'Versi ini sudah tidak didukung. Update untuk melanjutkan scan.',
                      style: TextStyle(
                        fontSize: 17,
                        height: 1.4,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  if (_phase == _Phase.downloading) _progressCard(),
                  if (_phase == _Phase.readyToInstall)
                    const Text(
                      'Unduhan selesai. Ikuti layar instalasi Android. Jika diminta, '
                      'izinkan "Instal aplikasi tak dikenal" untuk GR Scanner.',
                      style: TextStyle(
                        fontSize: 15,
                        height: 1.45,
                        color: AppColors.textStrong,
                      ),
                    ),
                  if (_phase == _Phase.failed)
                    Text(
                      _error,
                      style: const TextStyle(
                        fontSize: 15,
                        color: AppColors.danger,
                      ),
                    ),
                  if (notes.isNotEmpty)
                    NoteBox(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Yang baru',
                            style: TextStyle(fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(height: 4),
                          Text(notes, style: const TextStyle(fontSize: 14)),
                        ],
                      ),
                    ),
                  if (_pending > 0)
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: AppColors.warningTint,
                        border: Border.all(color: AppColors.warningBorder),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(
                            Icons.cloud_upload_outlined,
                            color: AppColors.warning,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text.rich(
                              TextSpan(
                                children: [
                                  TextSpan(
                                    text: '$_pending scan menunggu sinkronisasi.',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  const TextSpan(
                                    text: ' Data ini tetap tersimpan setelah update.',
                                  ),
                                ],
                              ),
                              style: const TextStyle(
                                fontSize: 14,
                                height: 1.4,
                                color: AppColors.warningText,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ], 16),
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(24, 0, 24, 16 + padding.bottom),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_phase == _Phase.downloading)
                  const FilledButton(onPressed: null, child: Text('Mengunduh…'))
                else
                  FilledButton.icon(
                    onPressed: _startUpdate,
                    icon: const Icon(Icons.download_rounded),
                    label: Text(switch (_phase) {
                      _Phase.readyToInstall => 'Buka installer',
                      _Phase.failed => 'Coba lagi',
                      _ => 'Update sekarang',
                    }),
                  ),
                if (!required && _phase != _Phase.downloading) ...[
                  const SizedBox(height: 4),
                  TextButton(onPressed: _later, child: const Text('Nanti')),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _progressCard() {
    final pct = _progress == null ? null : (_progress! * 100).round();
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Expanded(
                child: Text(
                  _source.isEmpty ? 'Mengunduh' : 'Mengunduh dari $_source',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (pct != null)
                Text(
                  '$pct%',
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    color: AppColors.action,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(5),
            child: LinearProgressIndicator(
              value: _progress,
              minHeight: 10,
              backgroundColor: AppColors.actionTint,
            ),
          ),
        ],
      ),
    );
  }
}
