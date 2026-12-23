import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/services/api_client.dart';
import '../../core/services/tag_fifo_service.dart';
import '../../shared/app_colors.dart';
import '../../shared/app_theme.dart';
import '../../shared/format.dart';
import '../../shared/widgets/camera_overlay.dart';
import '../../shared/widgets/result_panel.dart';
import '../scan/scan_page.dart' show globalFlashEnabled;
import 'pair_guard.dart';
import 'pair_message.dart';

/// Pencocokan: langkah 1 scan label box, langkah 2 scan TAG FIFO-nya.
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

typedef _Hint = (String, String);

class _PairPageState extends State<PairPage> {
  final _guard = PairGuard();
  MobileScannerController? _camera;

  _Step _step = _Step.label;

  /// Pembacaan kamera diabaikan (menunggu server atau lembar hasil terbuka).
  bool _busy = false;
  bool _waitingServer = false;

  /// Lembar gagal terbuka: kamera berhenti sampai operator memilih tombol.
  bool _stopped = false;
  _Hint? _hint;
  Timer? _hintTimer;

  /// Label box baru saja terbaca: tanda besar menutupi kamera sebentar. Tidak
  /// menahan scan, TAG yang terbaca selama ini langsung diproses.
  bool _labelFlash = false;
  Timer? _flashTimer;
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
    _flashTimer?.cancel();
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
            ? ('Ini TAG FIFO', 'Arahkan ke label box')
            : ('Ini bukan TAG FIFO', 'Arahkan ke TAG FIFO-nya'),
      );
      return;
    }
    if (!isNew) {
      _flashHint(('Baru saja discan', 'Jauhkan kamera untuk scan ulang'));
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

  void _flashHint(_Hint hint) {
    // Label box-nya masih di depan kamera sesudah terbaca: itu wajar.
    if (_labelFlash) return;
    _hintTimer?.cancel();
    _hintTimer = Timer(const Duration(milliseconds: 900), () {
      if (mounted) setState(() => _hint = null);
    });
    if (_hint != hint) setState(() => _hint = hint);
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
          _hint = null;
          _labelFlash = true;
        });
        _flashTimer?.cancel();
        _flashTimer = Timer(const Duration(milliseconds: 1500), () {
          if (mounted) setState(() => _labelFlash = false);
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
    setState(() {
      _busy = _waitingServer = true;
      _labelFlash = false;
    });
    try {
      final result = await TagFifoService.pair(_labelCode, tag);
      if (!mounted) return;
      setState(() => _waitingServer = false);

      if (result.isPaired || await _recordedEarlier(result)) {
        if (!mounted) return;
        await _showSuccess(result, tag);
        _reset(done: true);
      } else {
        final action = await _showError(result, tag: tag);
        if (action == _ErrorAction.retry) return _pair(tag);
        // TAG salah: label box tetap, operator cukup mencari TAG yang benar.
        final sameLabelStillUsable =
            result.code == 'MISMATCH' ||
            result.code == 'NOT_TAG' ||
            result.canRetry;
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
      _labelFlash = false;
    });
  }

  Future<void> _showSuccess(TagFifoResult result, String tag) async {
    HapticFeedback.heavyImpact();
    await showResultSheet<void>(
      context,
      child: _SuccessSheet(
        result: result,
        label: _label,
        tagId: TagFifoService.tagId(tag),
        meta: 'Pukul ${formatHm(widget.clock())} · ke-${_doneCount + 1} di sesi ini',
      ),
    );
  }

  Future<_ErrorAction?> _showError(TagFifoResult result, {String? tag}) async {
    HapticFeedback.vibrate();
    SystemSound.play(SystemSoundType.alert);
    setState(() => _stopped = true);
    final action = await showResultSheet<_ErrorAction>(
      context,
      dismissible: false,
      child: _ErrorSheet(
        result: result,
        label: _label,
        tag: tag,
      ),
    );
    if (mounted) setState(() => _stopped = false);
    if (action == _ErrorAction.openArrival && mounted) {
      await _disposeCamera();
      if (!mounted) return action;
      Navigator.pushReplacementNamed(context, '/scan');
    }
    return action;
  }

  /// Halaman lama masih hidup selama animasi pindah halaman, dan dispose()-nya
  /// baru jalan sesudahnya. Kamera dilepas sekarang juga; kalau menunggu,
  /// pelepasannya ikut mematikan kamera halaman scan berikutnya.
  Future<void> _disposeCamera() async {
    final camera = _camera;
    if (camera == null) return;
    _camera = null;
    if (mounted) setState(() {});
    await WidgetsBinding.instance.endOfFrame;
    try {
      await camera.dispose();
    } catch (e) {
      debugPrint('[PairPage] lepas kamera gagal: $e');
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
        if (didPop) _disposeCamera();
      },
      child: Scaffold(
        backgroundColor: AppColors.camera,
        appBar: AppBar(
          title: const Text('Scan Pencocokan'),
          actions: [
            IconButton(
              tooltip: 'Senter',
              icon: Icon(
                globalFlashEnabled
                    ? Icons.flashlight_on_rounded
                    : Icons.flashlight_off_rounded,
              ),
              onPressed: _toggleTorch,
            ),
            const SizedBox(width: 4),
          ],
        ),
        body: SafeArea(
          top: false,
          child: Column(
            children: [
              _buildStepPanel(),
              Expanded(child: _buildCamera()),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStepPanel() {
    final label = _label;
    return Material(
      color: Colors.white,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Stepper(step: _step),
            const SizedBox(height: 14),
            if (label == null)
              const NoteBox(
                child: Text.rich(
                  TextSpan(
                    text: 'Scan barcode di ',
                    children: [
                      TextSpan(
                        text: 'label box',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      TextSpan(text: ' dulu. Setelah itu scan QR di '),
                      TextSpan(
                        text: 'TAG FIFO',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      TextSpan(text: '-nya.'),
                    ],
                  ),
                  style: TextStyle(color: AppColors.textStrong),
                ),
              )
            else
              _ScannedLabel(result: label, onChange: _busy ? null : _reset),
          ],
        ),
      ),
    );
  }

  Widget _buildCamera() {
    final hint = _hint;
    final label = _label;
    final frame = CameraOverlay(
      dimmed: _stopped,
      pill: _waitingServer
          ? CameraPill.busy(
              _step == _Step.label ? 'Memeriksa label box…' : 'Mencocokkan…',
            )
          : hint != null
          ? CameraPill.warning(hint.$1, detail: hint.$2)
          : _stopped
          ? const CameraPill.stopped('Kamera berhenti')
          : CameraPill(
              _step == _Step.label
                  ? 'Scan barcode label box'
                  : 'Sekarang scan QR di TAG FIFO',
            ),
      footer: _doneCount == 0
          ? null
          : Text(
              '$_doneCount label box selesai dicocokkan',
              style: const TextStyle(
                fontSize: 14,
                color: AppColors.borderInput,
              ),
            ),
    );
    final overlay = Stack(
      fit: StackFit.expand,
      children: [
        frame,
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 150),
          child: _labelFlash && label != null
              ? ScanFlash(
                  title: 'Label box terscan',
                  detail:
                      '${label.text('material')} · ${formatQty(label.data['quantity'])} pcs',
                  next: 'Sekarang scan TAG FIFO-nya',
                )
              : const SizedBox.shrink(),
        ),
      ],
    );

    final builder = widget.cameraBuilder;
    if (builder != null) {
      return Stack(fit: StackFit.expand, children: [builder(_onCodes), overlay]);
    }
    final camera = _camera;
    if (camera == null) return const ColoredBox(color: AppColors.camera);
    return MobileScanner(
      controller: camera,
      onDetect: (capture) => _onCodes([
        for (final b in capture.barcodes)
          if (b.rawValue?.trim().isNotEmpty ?? false) b.rawValue!,
      ]),
      overlayBuilder: (_, _) => overlay,
      errorBuilder: (_, _) => const CameraUnavailable(),
    );
  }
}

class _Stepper extends StatelessWidget {
  final _Step step;
  const _Stepper({required this.step});

  @override
  Widget build(BuildContext context) {
    final onTag = step == _Step.tag;
    TextStyle style(bool active) => TextStyle(
      fontSize: 15,
      fontWeight: active ? FontWeight.w700 : FontWeight.w500,
      color: active ? AppColors.text : AppColors.textSecondary,
    );
    return Row(
      children: [
        _StepDot(number: 1, done: onTag, active: !onTag),
        const SizedBox(width: 8),
        Flexible(
          flex: 3,
          child: Text(
            'Label box',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: style(!onTag),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          flex: 2,
          child: Container(
            height: 3,
            decoration: BoxDecoration(
              color: onTag ? AppColors.action : AppColors.borderInput,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ),
        const SizedBox(width: 10),
        _StepDot(number: 2, done: false, active: onTag),
        const SizedBox(width: 8),
        Flexible(
          flex: 3,
          child: Text(
            'TAG FIFO',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: style(onTag),
          ),
        ),
      ],
    );
  }
}

class _StepDot extends StatelessWidget {
  final int number;
  final bool done;
  final bool active;

  const _StepDot({
    required this.number,
    required this.done,
    required this.active,
  });

  @override
  Widget build(BuildContext context) {
    final bg = done
        ? AppColors.success
        : active
        ? AppColors.action
        : AppColors.divider;
    return Container(
      width: 30,
      height: 30,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
      child: done
          ? const Icon(Icons.check_rounded, color: Colors.white, size: 20)
          : Text(
              '$number',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: active ? Colors.white : AppColors.textSecondary,
              ),
            ),
    );
  }
}

/// Label box langkah 1, untuk dicocokkan dengan tulisan di TAG FIFO.
class _ScannedLabel extends StatelessWidget {
  final TagFifoResult result;
  final VoidCallback? onChange;

  const _ScannedLabel({required this.result, this.onChange});

  @override
  Widget build(BuildContext context) {
    final job = result.text('job_no');
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
      decoration: BoxDecoration(
        color: AppColors.actionTint,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'LABEL BOX TERSCAN',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AppColors.action,
                  ),
                ),
                const SizedBox(height: 2),
                Wrap(
                  children: [
                    Text(result.text('material'), style: _bold18),
                    Text(
                      ' · ${formatQty(result.data['quantity'])} pcs',
                      style: _bold18,
                    ),
                  ],
                ),
                if (job.isNotEmpty)
                  Text(
                    'Job $job',
                    style: const TextStyle(
                      fontSize: 14,
                      color: AppColors.textStrong,
                    ),
                  ),
                Text(
                  result.text('id_box_label'),
                  style: const TextStyle(
                    fontFamily: AppColors.mono,
                    fontSize: 12,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          OutlinedButton(
            onPressed: onChange,
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, 44),
              padding: const EdgeInsets.symmetric(horizontal: 14),
              foregroundColor: AppColors.action,
              backgroundColor: Colors.white,
              side: const BorderSide(color: AppColors.actionBorder, width: 1.5),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
              textStyle: const TextStyle(
                fontFamily: appFont,
                fontSize: 14,
                fontWeight: FontWeight.w700,
              ),
            ),
            child: const Text('Ganti'),
          ),
        ],
      ),
    );
  }

  static const _bold18 = TextStyle(fontSize: 18, fontWeight: FontWeight.w700);
}

/// Ekor ID untuk kartu sempit: `…0100-001`.
String _tail(String id) => id.length <= 10 ? id : '…${id.substring(id.length - 9)}';

class _SuccessSheet extends StatefulWidget {
  final TagFifoResult result;
  final TagFifoResult? label;
  final String tagId;
  final String meta;

  const _SuccessSheet({
    required this.result,
    required this.label,
    required this.tagId,
    required this.meta,
  });

  @override
  State<_SuccessSheet> createState() => _SuccessSheetState();
}

class _SuccessSheetState extends State<_SuccessSheet> {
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

  String _text(String key) {
    final v = widget.result.text(key);
    return v.isNotEmpty ? v : widget.label?.text(key) ?? '';
  }

  @override
  Widget build(BuildContext context) {
    final lokasi = _text('lokasi');
    final id = _text('id_box_label');
    return PopScope(
      onPopInvokedWithResult: (_, _) => _timer.cancel(),
      child: ResultBody(
        band: const ResultBand(
          tone: ResultTone.success,
          icon: Icons.check_rounded,
          title: 'Berhasil dicocokkan',
          subtitle: 'TAG FIFO cocok dengan label box',
        ),
        children: [
          Row(
            children: [
              Expanded(
                child: _MiniCard(
                  caption: 'LABEL BOX',
                  title: _text('material'),
                  detail: _tail(id),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                width: 36,
                height: 36,
                decoration: const BoxDecoration(
                  color: AppColors.successTint,
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.link_rounded,
                  color: AppColors.success,
                  size: 20,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _MiniCard(
                  caption: lokasi.isEmpty ? 'TAG FIFO' : 'SIMPAN DI',
                  title: lokasi.isEmpty ? 'Cocok' : lokasi,
                  detail: _tail(widget.tagId),
                ),
              ),
            ],
          ),
          Text(
            widget.meta,
            style: const TextStyle(fontSize: 14, color: AppColors.textSecondary),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cocokkan label box berikutnya'),
          ),
        ],
      ),
    );
  }
}

class _MiniCard extends StatelessWidget {
  final String caption;
  final String title;
  final String detail;

  const _MiniCard({
    required this.caption,
    required this.title,
    required this.detail,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            caption,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            title.isEmpty ? '-' : title,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
          Text(
            detail,
            style: const TextStyle(
              fontFamily: AppColors.mono,
              fontSize: 12,
              color: AppColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

class _ErrorSheet extends StatelessWidget {
  final TagFifoResult result;
  final TagFifoResult? label;
  final String? tag;

  const _ErrorSheet({required this.result, this.label, this.tag});

  @override
  Widget build(BuildContext context) {
    final message = PairMessage.of(result);
    final code = result.code;
    final isMismatch = code == 'MISMATCH';
    final tagStep = tag != null;

    // Merah = salah barang. Oranye = barangnya tidak salah, ada hal lain dulu.
    final tone = isMismatch || code == 'CANCELED'
        ? ResultTone.danger
        : ResultTone.warning;
    final icon = isMismatch
        ? Icons.close_rounded
        : code == TagFifoResult.network
        ? Icons.wifi_off_rounded
        : Icons.priority_high_rounded;

    final labelId = label?.text('id_box_label') ?? '';
    final tagId = tag == null ? '' : TagFifoService.tagId(tag!);
    final suffix = labelId.contains('-') ? labelId.split('-').last : '';
    final action = isMismatch && suffix.isNotEmpty
        ? 'cari TAG FIFO yang nomornya berakhiran -$suffix, lalu scan lagi.'
        : message.action;

    void close(_ErrorAction a) => Navigator.pop(context, a);

    return PopScope(
      canPop: false,
      child: ResultBody(
        band: ResultBand(tone: tone, icon: icon, title: message.title),
        children: [
          if (isMismatch)
            InfoRows(
              labelWidth: 92,
              items: [
                InfoItem.custom(
                  'Label box',
                  _CodeDiff(code: labelId, other: tagId, tone: ResultTone.success),
                ),
                InfoItem.custom(
                  'TAG discan',
                  _CodeDiff(code: tagId, other: labelId, tone: ResultTone.danger),
                ),
              ],
            )
          else if (tagStep && label != null)
            InfoRows(
              labelWidth: 92,
              items: [
                InfoItem(
                  'Label box',
                  '${label!.text('material')} · ${formatQty(label!.data['quantity'])} pcs',
                ),
                InfoItem('TAG discan', TagFifoService.tagId(tag!), mono: true),
              ],
            )
          else if (result.text('material').isNotEmpty)
            _LabelSummary(result: result),
          NoteBox(
            child: Text.rich(
              TextSpan(
                children: [
                  const TextSpan(
                    text: 'Yang perlu dilakukan: ',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  TextSpan(text: action),
                ],
              ),
            ),
          ),
          ...switch (code) {
            _ when result.canRetry => [
              FilledButton.icon(
                onPressed: () => close(_ErrorAction.retry),
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Coba lagi'),
              ),
              TextButton(
                onPressed: () => close(_ErrorAction.again),
                child: const Text('Tutup'),
              ),
            ],
            'MISMATCH' || 'NOT_TAG' when tagStep => [
              FilledButton(
                onPressed: () => close(_ErrorAction.again),
                child: const Text('Scan TAG lagi'),
              ),
              OutlinedButton(
                onPressed: () => close(_ErrorAction.changeLabel),
                child: const Text('Ganti label box'),
              ),
            ],
            'NOT_SCANNED' => [
              FilledButton(
                onPressed: () => close(_ErrorAction.openArrival),
                child: const Text('Buka Scan Kedatangan'),
              ),
              OutlinedButton(
                onPressed: () => close(_ErrorAction.again),
                child: const Text('Scan label box lain'),
              ),
            ],
            _ => [
              FilledButton(
                onPressed: () => close(_ErrorAction.again),
                child: const Text('Scan label box lain'),
              ),
            ],
          },
        ],
      ),
    );
  }
}

class _LabelSummary extends StatelessWidget {
  final TagFifoResult result;
  const _LabelSummary({required this.result});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'LABEL BOX',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            '${result.text('material')} · ${formatQty(result.data['quantity'])} pcs',
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
          ),
          if (result.text('id_box_label').isNotEmpty)
            Text(
              result.text('id_box_label'),
              style: const TextStyle(
                fontFamily: AppColors.mono,
                fontSize: 12,
                color: AppColors.textSecondary,
              ),
            ),
        ],
      ),
    );
  }
}

/// ID lengkap; bagian yang berbeda dari [other] disorot.
class _CodeDiff extends StatelessWidget {
  final String code;
  final String other;
  final ResultTone tone;

  const _CodeDiff({required this.code, required this.other, required this.tone});

  @override
  Widget build(BuildContext context) {
    var same = 0;
    while (same < code.length &&
        same < other.length &&
        code[same] == other[same]) {
      same++;
    }
    // Sorot mulai dari segmen terakhir yang berbeda (mis. `-002`).
    final cut = code.lastIndexOf('-', same) + 1;
    final start = cut > 0 && cut <= same ? cut : same;
    return Text.rich(
      TextSpan(
        text: code.substring(0, start),
        children: [
          if (start < code.length)
            TextSpan(
              text: code.substring(start),
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: tone.color,
                backgroundColor: tone == ResultTone.success
                    ? AppColors.successTint
                    : AppColors.dangerTint,
              ),
            ),
        ],
      ),
      style: const TextStyle(
        fontFamily: AppColors.mono,
        fontSize: 12,
        letterSpacing: -0.2,
        fontWeight: FontWeight.w500,
        height: 1.55,
      ),
    );
  }
}
