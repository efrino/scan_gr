import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/services/api_client.dart';
import '../../core/services/tag_fifo_service.dart';
import '../../shared/app_colors.dart';
import '../scan/scan_page.dart' show globalFlashEnabled;
import 'pair_guard.dart';
import 'pair_message.dart';

/// Pengawinan: langkah 1 scan label box, langkah 2 scan TAG FIFO-nya.
class PairPage extends StatefulWidget {
  const PairPage({super.key, this.cameraBuilder, this.clock = DateTime.now});

  /// Pengganti kamera untuk test.
  @visibleForTesting
  final Widget Function(void Function(List<String> codes) onCodes)?
  cameraBuilder;

  @visibleForTesting
  final DateTime Function() clock;

  @override
  State<PairPage> createState() => _PairPageState();
}

enum _Step { label, tag }

enum _ErrorAction { again, retry, changeLabel, openArrival }

class _PairPageState extends State<PairPage> {
  final _guard = PairGuard();
  MobileScannerController? _camera;

  _Step _step = _Step.label;

  /// Pembacaan kamera diabaikan (menunggu server atau dialog terbuka).
  bool _busy = false;
  bool _waitingServer = false;
  String? _hint;
  Timer? _hintTimer;
  int _doneCount = 0;

  String _labelCode = '';
  TagFifoResult? _label;

  @override
  void initState() {
    super.initState();
    if (widget.cameraBuilder == null) {
      _camera = MobileScannerController(torchEnabled: globalFlashEnabled);
    }
  }

  @override
  void dispose() {
    _hintTimer?.cancel();
    _camera?.dispose();
    super.dispose();
  }

  /// Satu gambar kamera bisa memuat label box dan TAG sekaligus: yang dipakai
  /// adalah yang sedang ditunggu.
  void _onCodes(List<String> codes) {
    final wantTag = _step == _Step.tag;
    final code =
        codes.where((c) => TagFifoService.isTag(c) == wantTag).firstOrNull ??
        codes.firstOrNull;
    if (code != null) _onCode(code);
  }

  void _onCode(String code) {
    if (!mounted || code.trim().isEmpty) return;
    final now = widget.clock();
    final isNew = _guard.isNew(code, now);
    if (_busy) return;

    final isTag = TagFifoService.isTag(code);
    if (isTag != (_step == _Step.tag)) {
      _flashHint(
        isTag
            ? 'Ini TAG FIFO. Arahkan ke label box'
            : 'Ini bukan TAG FIFO. Arahkan ke TAG FIFO-nya',
      );
      return;
    }
    if (!isNew) {
      _flashHint('Baru saja discan. Jauhkan kamera untuk scan ulang');
      return;
    }
    _guard.remember(code, now);
    HapticFeedback.selectionClick();
    if (isTag) {
      _pair(code);
    } else {
      _checkLabel(code);
    }
  }

  void _flashHint(String text) {
    _hintTimer?.cancel();
    _hintTimer = Timer(const Duration(milliseconds: 900), () {
      if (mounted) setState(() => _hint = null);
    });
    if (_hint != text) setState(() => _hint = text);
  }

  Future<void> _checkLabel(String code) async {
    setState(() => _busy = _waitingServer = true);
    try {
      final result = await TagFifoService.check(code);
      if (!mounted) return;
      setState(() => _waitingServer = false);
      if (result.isReady) {
        HapticFeedback.mediumImpact();
        setState(() {
          _labelCode = code;
          _label = result;
          _step = _Step.tag;
        });
      } else if (await _showError(result) == _ErrorAction.retry) {
        return _checkLabel(code);
      }
    } on UnauthorizedException {
      return;
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _pair(String tag) async {
    setState(() => _busy = _waitingServer = true);
    try {
      final result = await TagFifoService.pair(_labelCode, tag);
      if (!mounted) return;
      setState(() => _waitingServer = false);

      if (result.isPaired || await _recordedEarlier(result)) {
        if (!mounted) return;
        await _showSuccess(result);
        _reset(done: true);
      } else {
        final action = await _showError(result, tag: tag);
        if (action == _ErrorAction.retry) return _pair(tag);
        final sameLabelStillUsable =
            result.code == 'MISMATCH' || result.canRetry;
        if (action == _ErrorAction.changeLabel || !sameLabelStillUsable) {
          _reset();
        }
      }
    } on UnauthorizedException {
      return;
    }
    if (mounted) setState(() => _busy = false);
  }

  /// Langkah 1 memastikan label box ini belum kawin, jadi bila kini tercatat
  /// atas nama akun ini, itu kiriman kita yang jawabannya hilang di jaringan.
  Future<bool> _recordedEarlier(TagFifoResult result) async {
    if (!result.isAlreadyPaired) return false;
    final prefs = await SharedPreferences.getInstance();
    final nik = prefs.getString('nik')?.trim() ?? '';
    return nik.isNotEmpty && nik == result.text('paired_by');
  }

  void _reset({bool done = false}) {
    if (!mounted) return;
    setState(() {
      if (done) _doneCount++;
      _step = _Step.label;
      _labelCode = '';
      _label = null;
      _hint = null;
    });
  }

  Future<void> _showSuccess(TagFifoResult result) async {
    HapticFeedback.heavyImpact();
    await showDialog<void>(
      context: context,
      barrierColor: Colors.black87,
      builder: (_) => _SuccessDialog(result: result),
    );
  }

  Future<_ErrorAction?> _showError(TagFifoResult result, {String? tag}) async {
    HapticFeedback.vibrate();
    SystemSound.play(SystemSoundType.alert);
    final action = await showDialog<_ErrorAction>(
      context: context,
      barrierDismissible: false,
      barrierColor: Colors.black87,
      builder: (_) => _ErrorDialog(
        result: result,
        isTagStep: _step == _Step.tag,
        labelId: _label?.text('id_box_label'),
        tagId: tag == null ? null : TagFifoService.tagId(tag),
      ),
    );
    if (action == _ErrorAction.openArrival && mounted) {
      await _releaseCamera();
      if (!mounted) return action;
      Navigator.pushReplacementNamed(context, '/scan');
    }
    return action;
  }

  /// Halaman lama masih hidup selama animasi pindah halaman. Kamera dilepas
  /// lebih dulu, kalau tidak halaman kamera berikutnya gagal membukanya.
  Future<void> _releaseCamera() async {
    try {
      await _camera?.stop();
    } catch (e) {
      debugPrint('[PairPage] stop kamera gagal: $e');
    }
  }

  Future<void> _toggleTorch() async {
    try {
      await _camera?.toggleTorch();
      if (mounted) setState(() => globalFlashEnabled = !globalFlashEnabled);
    } catch (e) {
      debugPrint('[PairPage] toggleTorch gagal: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _releaseCamera();
      },
      child: Scaffold(
        backgroundColor: Colors.white,
        appBar: AppBar(
          title: const Text(
            'Scan Pengawinan',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          backgroundColor: AppColors.pairing,
          foregroundColor: Colors.white,
          centerTitle: true,
          actions: [
            IconButton(
              tooltip: 'Lampu',
              icon: Icon(globalFlashEnabled ? Icons.flash_on : Icons.flash_off),
              onPressed: _toggleTorch,
            ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: Column(
            children: [
              _Instruction(step: _step),
              Expanded(flex: 5, child: _buildCamera()),
              Expanded(flex: 4, child: _buildPanel()),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCamera() {
    final message = _waitingServer
        ? (_step == _Step.label ? 'Memeriksa label box...' : 'Mengawinkan...')
        : _hint;

    return Stack(
      fit: StackFit.expand,
      children: [
        widget.cameraBuilder?.call(_onCodes) ??
            MobileScanner(
              controller: _camera,
              onDetect: (capture) => _onCodes([
                for (final b in capture.barcodes)
                  if (b.rawValue?.trim().isNotEmpty ?? false) b.rawValue!,
              ]),
              errorBuilder: (_, _) => const _CameraError(),
            ),
        IgnorePointer(
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: Border.all(color: Colors.white, width: 4),
                borderRadius: BorderRadius.circular(20),
              ),
            ),
          ),
        ),
        if (message != null)
          Align(
            alignment: Alignment.bottomCenter,
            child: Container(
              width: double.infinity,
              color: _waitingServer ? Colors.black87 : Colors.orange.shade900,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (_waitingServer)
                    const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(
                        color: Colors.white,
                        strokeWidth: 2.5,
                      ),
                    )
                  else
                    const Icon(Icons.open_with_rounded, color: Colors.white),
                  const SizedBox(width: 12),
                  Flexible(
                    child: Text(
                      message,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildPanel() {
    final label = _label;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _StepTile(
            number: 1,
            title: 'Label Box',
            active: _step == _Step.label,
            done: label != null,
            child: label == null ? null : _LabelDetail(result: label),
          ),
          const SizedBox(height: 10),
          _StepTile(
            number: 2,
            title: 'TAG FIFO',
            active: _step == _Step.tag,
            done: false,
          ),
          const SizedBox(height: 12),
          if (label != null)
            OutlinedButton.icon(
              onPressed: _busy ? null : _reset,
              icon: const Icon(Icons.restart_alt_rounded),
              label: const Text('Ganti label box'),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.pairing,
                minimumSize: const Size.fromHeight(48),
                textStyle: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
            )
          else if (_doneCount > 0)
            Text(
              '$_doneCount label box selesai dikawinkan',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: Colors.green.shade800,
              ),
            ),
        ],
      ),
    );
  }
}

class _Instruction extends StatelessWidget {
  final _Step step;
  const _Instruction({required this.step});

  @override
  Widget build(BuildContext context) {
    final isTag = step == _Step.tag;
    return Container(
      width: double.infinity,
      color: AppColors.pairing,
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
      child: Text(
        isTag ? 'Sekarang scan TAG FIFO-nya' : 'Scan barcode label box',
        textAlign: TextAlign.center,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 20,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }
}

class _StepTile extends StatelessWidget {
  final int number;
  final String title;
  final bool active;
  final bool done;
  final Widget? child;

  const _StepTile({
    required this.number,
    required this.title,
    required this.active,
    required this.done,
    this.child,
  });

  @override
  Widget build(BuildContext context) {
    final color = done
        ? Colors.green.shade700
        : active
        ? AppColors.pairing
        : Colors.grey.shade500;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: active || done
            ? color.withValues(alpha: 0.07)
            : Colors.grey.shade50,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: active || done ? color : Colors.grey.shade300,
          width: active ? 2 : 1,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 16,
            backgroundColor: color,
            child: done
                ? const Icon(Icons.check_rounded, color: Colors.white, size: 20)
                : Text(
                    '$number',
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 32),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          title,
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.bold,
                            color: active || done
                                ? Colors.black87
                                : Colors.grey.shade600,
                          ),
                        ),
                      ),
                      Text(
                        done
                            ? 'Sudah discan'
                            : active
                            ? 'Scan sekarang'
                            : 'Berikutnya',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: color,
                        ),
                      ),
                    ],
                  ),
                ),
                ?child,
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Keterangan label box untuk dicocokkan dengan tulisan di TAG FIFO.
class _LabelDetail extends StatelessWidget {
  final TagFifoResult result;
  const _LabelDetail({required this.result});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          result.text('material'),
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 2),
        Text(
          [
            if (result.text('job_no').isNotEmpty)
              'Job ${result.text('job_no')}',
            '${formatQty(result.data['quantity'])} pcs',
          ].join(', '),
          style: TextStyle(fontSize: 14, color: Colors.grey.shade800),
        ),
        const SizedBox(height: 2),
        Text(
          result.text('id_box_label'),
          style: TextStyle(fontSize: 13, color: Colors.grey.shade700),
        ),
      ],
    );
  }
}

String formatQty(dynamic raw) {
  final n = raw is num ? raw : num.tryParse('${raw ?? ''}');
  if (n == null) return '-';
  return n == n.roundToDouble() ? '${n.toInt()}' : '$n';
}

class _SuccessDialog extends StatefulWidget {
  final TagFifoResult result;
  const _SuccessDialog({required this.result});

  @override
  State<_SuccessDialog> createState() => _SuccessDialogState();
}

class _SuccessDialogState extends State<_SuccessDialog> {
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(const Duration(milliseconds: 2500), () {
      if (mounted) Navigator.of(context).pop();
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.result;
    final lokasi = r.text('lokasi');
    return PopScope(
      onPopInvokedWithResult: (_, _) => _timer.cancel(),
      child: _ResultDialog(
        color: Colors.green.shade700,
        icon: Icons.check_rounded,
        title: 'Berhasil dikawinkan',
        children: [
          Text(
            r.text('material'),
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          ),
          if (lokasi.isNotEmpty) ...[
            const SizedBox(height: 16),
            const Text('Simpan di', style: TextStyle(fontSize: 14)),
            Text(
              lokasi,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
            ),
          ],
          const SizedBox(height: 20),
          _DialogButton(
            label: 'Lanjut',
            color: Colors.green.shade700,
            onPressed: () => Navigator.pop(context),
          ),
        ],
      ),
    );
  }
}

class _ErrorDialog extends StatelessWidget {
  final TagFifoResult result;
  final bool isTagStep;
  final String? labelId;
  final String? tagId;

  const _ErrorDialog({
    required this.result,
    required this.isTagStep,
    this.labelId,
    this.tagId,
  });

  @override
  Widget build(BuildContext context) {
    final message = PairMessage.of(result);
    final isMismatch = result.code == 'MISMATCH';

    // Merah = salah barang. Oranye = barangnya tidak salah, ada hal lain dulu.
    final color = isMismatch || result.code == 'CANCELED'
        ? Colors.red.shade700
        : Colors.orange.shade900;

    void close(_ErrorAction a) => Navigator.pop(context, a);

    return PopScope(
      canPop: false,
      child: _ResultDialog(
        color: color,
        icon: isMismatch ? Icons.close_rounded : Icons.priority_high_rounded,
        title: message.title,
        children: [
          Text(
            message.action,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 16, height: 1.35),
          ),
          if (isMismatch) ...[
            const SizedBox(height: 16),
            _CodeRow(label: 'Label box', code: labelId ?? '-'),
            const SizedBox(height: 6),
            _CodeRow(label: 'TAG FIFO', code: tagId ?? '-', color: color),
          ],
          const SizedBox(height: 20),
          if (result.canRetry) ...[
            _DialogButton(
              label: 'Coba Lagi',
              color: color,
              onPressed: () => close(_ErrorAction.retry),
            ),
            TextButton(
              onPressed: () => close(_ErrorAction.again),
              child: const Text('Tutup'),
            ),
          ] else if (isMismatch) ...[
            _DialogButton(
              label: 'Scan TAG Lagi',
              color: color,
              onPressed: () => close(_ErrorAction.again),
            ),
            TextButton(
              onPressed: () => close(_ErrorAction.changeLabel),
              child: const Text('Ganti label box'),
            ),
          ] else if (result.code == 'NOT_SCANNED') ...[
            _DialogButton(
              label: 'Buka Scan Kedatangan',
              color: AppColors.arrival,
              onPressed: () => close(_ErrorAction.openArrival),
            ),
            TextButton(
              onPressed: () => close(_ErrorAction.again),
              child: const Text('Scan label box lain'),
            ),
          ] else
            _DialogButton(
              label: 'Scan Label Box Lain',
              color: color,
              onPressed: () => close(_ErrorAction.again),
            ),
        ],
      ),
    );
  }
}

class _ResultDialog extends StatelessWidget {
  final Color color;
  final IconData icon;
  final String title;
  final List<Widget> children;

  const _ResultDialog({
    required this.color,
    required this.icon,
    required this.title,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.white,
      clipBehavior: Clip.antiAlias,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: double.infinity,
              color: color,
              padding: const EdgeInsets.fromLTRB(20, 24, 20, 20),
              child: Column(
                children: [
                  Icon(icon, color: Colors.white, size: 64),
                  const SizedBox(height: 8),
                  Text(
                    title,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
              child: Column(children: children),
            ),
          ],
        ),
      ),
    );
  }
}

class _DialogButton extends StatelessWidget {
  final String label;
  final Color color;
  final VoidCallback onPressed;

  const _DialogButton({
    required this.label,
    required this.color,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return FilledButton(
      onPressed: onPressed,
      style: FilledButton.styleFrom(
        backgroundColor: color,
        foregroundColor: Colors.white,
        minimumSize: const Size.fromHeight(52),
        textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      child: Text(label),
    );
  }
}

class _CodeRow extends StatelessWidget {
  final String label;
  final String code;
  final Color? color;

  const _CodeRow({required this.label, required this.code, this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.grey.shade100,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(fontSize: 13, color: Colors.grey.shade700),
          ),
          Text(
            code,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

class _CameraError extends StatelessWidget {
  const _CameraError();

  @override
  Widget build(BuildContext context) {
    return const ColoredBox(
      color: Colors.black87,
      child: Center(
        child: Padding(
          padding: EdgeInsets.all(40),
          child: Text(
            'Kamera tidak bisa dibuka. Izinkan akses kamera untuk GR Scanner di Setelan HP, lalu buka lagi menu ini.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white, fontSize: 16),
          ),
        ),
      ),
    );
  }
}
