import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/constants/api_constants.dart';
import '../../core/services/api_client.dart';
import '../../core/services/pending_scan_service.dart';
import '../../core/services/tag_fifo_service.dart';
import '../../shared/app_colors.dart';
import '../../shared/format.dart';
import '../../shared/widgets/camera_overlay.dart';
import '../../shared/widgets/result_panel.dart';
import '../../shared/route_observer.dart';
import '../pairing/pair_guard.dart';

// State global untuk menyimpan kondisi flash agar persisten antar halaman
bool globalFlashEnabled = false;

/// Dibawa dari Beranda supaya panel bisa menyebut jumlah scan hari ini.
class ScanPageArgs {
  final int? todayCount;

  /// `MB232042 · 08:12`
  final String? lastScan;

  const ScanPageArgs({this.todayCount, this.lastScan});
}

/// Scan kedatangan. Kamera selalu aktif: hasil tampil di panel bawah dan
/// label box berikutnya langsung bisa discan. Hanya scan gagal yang
/// menghentikan kamera sampai operator menekan "Scan ulang".
class ScanPage extends StatefulWidget {
  const ScanPage({super.key, this.cameraBuilder, this.clock = DateTime.now});

  /// Pengganti kamera untuk test.
  @visibleForTesting
  final Widget Function(void Function(List<String> codes) onCodes)?
  cameraBuilder;

  @visibleForTesting
  final DateTime Function() clock;

  @override
  State<ScanPage> createState() => _ScanPageState();
}

enum _Status { checking, success, duplicate, saved, failed }

class _Outcome {
  final _Status status;
  final String barcode;
  final Map<String, dynamic> data;
  final String title;
  final String subtitle;
  final List<String> steps;
  final DateTime at;

  _Outcome(
    this.status,
    this.barcode, {
    this.data = const {},
    this.title = '',
    this.subtitle = '',
    this.steps = const [],
  }) : at = DateTime.now();

  String text(String key) => data[key]?.toString().trim() ?? '';
  String get part => text('material').isEmpty ? barcode : text('material');
  String get idLabel =>
      text('id_box_label').isEmpty ? barcode : text('id_box_label');
  String get qty => text('quantity').isEmpty ? '' : formatQty(text('quantity'));
}

class _ScanPageState extends State<ScanPage> with RouteAware {
  final _guard = PairGuard();
  MobileScannerController? _camera;

  /// Menunggu server: pembacaan kamera diabaikan.
  bool _busy = false;

  /// Scan terakhir gagal: menunggu operator menekan "Scan ulang".
  bool _stopped = false;

  _Outcome? _outcome;
  bool _tagHint = false;
  Timer? _hintTimer;

  int _count = 0;
  bool _countIsToday = false;
  String? _lastScan;
  int _pending = 0;
  bool _argsRead = false;

  @override
  void initState() {
    super.initState();
    if (widget.cameraBuilder == null) {
      _camera = MobileScannerController(torchEnabled: globalFlashEnabled);
    }
    PendingScanService.changes.addListener(_loadPending);
    PendingScanService.lastSent.addListener(_onSentLater);
    _loadPending();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_argsRead) return;
    _argsRead = true;
    final route = ModalRoute.of(context);
    if (route != null) appRouteObserver.subscribe(this, route);
    final args = route?.settings.arguments;
    if (args is ScanPageArgs) {
      _count = args.todayCount ?? 0;
      _countIsToday = args.todayCount != null;
      _lastScan = args.lastScan;
    }
  }

  @override
  void dispose() {
    appRouteObserver.unsubscribe(this);
    _hintTimer?.cancel();
    PendingScanService.changes.removeListener(_loadPending);
    PendingScanService.lastSent.removeListener(_onSentLater);
    _camera?.dispose();
    super.dispose();
  }

  Future<void> _loadPending() async {
    final n = await PendingScanService.count();
    if (mounted) setState(() => _pending = n);
  }

  /// Scan yang tadi "Tersimpan di HP" ternyata terkirim di latar belakang.
  void _onSentLater() {
    final o = _outcome;
    if (!mounted || o?.status != _Status.saved) return;
    if (o!.barcode != PendingScanService.lastSent.value) return;
    final done = _Outcome(_Status.success, o.barcode, data: o.data);
    setState(() {
      _outcome = done;
      _count++;
      _lastScan = '${done.part} · ${formatHm(done.at)}';
    });
  }

  // ── Kamera ──────────────────────────────────────────────────────────────

  void _onCodes(List<String> codes) {
    if (!mounted) return;
    final now = widget.clock();
    final labels = [
      for (final c in codes)
        if (c.trim().isNotEmpty && !TagFifoService.isTag(c)) c.trim(),
    ];
    // Dicek sebelum _busy supaya kode yang masih di depan kamera tetap
    // tercatat terlihat dan tidak diproses ulang begitu server menjawab.
    final fresh = labels.where((c) => _guard.isNew(c, now)).toList();
    if (_busy || _stopped) return;

    if (labels.isEmpty) {
      if (codes.any(TagFifoService.isTag)) _showTagHint();
      return;
    }
    if (fresh.isEmpty) return;
    _guard.remember(fresh.first, now);
    _process(fresh.first);
  }

  void _showTagHint() {
    _hintTimer?.cancel();
    _hintTimer = Timer(const Duration(milliseconds: 1500), () {
      if (mounted) setState(() => _tagHint = false);
    });
    if (!_tagHint) setState(() => _tagHint = true);
  }

  Future<void> _process(String barcode) async {
    HapticFeedback.selectionClick();
    setState(() {
      _busy = true;
      _tagHint = false;
      _outcome = _Outcome(_Status.checking, barcode);
    });

    final outcome = await _scan(barcode);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _outcome = outcome;
      _stopped = outcome?.status == _Status.failed;
      if (outcome?.status == _Status.success) {
        _count++;
        _lastScan = '${outcome!.part} · ${formatHm(outcome.at)}';
      }
    });

    switch (outcome?.status) {
      case _Status.success:
        HapticFeedback.mediumImpact();
      case _Status.duplicate || _Status.saved:
        HapticFeedback.heavyImpact();
      case _Status.failed:
        HapticFeedback.vibrate();
        SystemSound.play(SystemSoundType.alert);
      default:
        break;
    }
  }

  /// "Scan ulang" setelah gagal. Label yang sama boleh langsung dicoba lagi.
  void _resume() {
    final barcode = _outcome?.barcode;
    if (barcode != null) _guard.forget(barcode);
    setState(() {
      _stopped = false;
      _outcome = null;
    });
  }

  Future<void> _releaseCamera() async {
    try {
      await _camera?.stop();
    } catch (e) {
      debugPrint('[ScanPage] stop kamera gagal: $e');
    }
  }

  /// Halaman ditinggalkan: kamera dilepas sekarang juga. Kalau menunggu
  /// dispose() (setelah animasi pindah), pelepasannya ikut mematikan kamera
  /// halaman scan berikutnya yang sudah menyala.
  Future<void> _disposeCamera() async {
    final camera = _camera;
    if (camera == null) return;
    _camera = null;
    if (mounted) setState(() {});
    await WidgetsBinding.instance.endOfFrame;
    try {
      await camera.dispose();
    } catch (e) {
      debugPrint('[ScanPage] lepas kamera gagal: $e');
    }
  }

  // Halaman lain menutupi halaman ini (mis. Riwayat dari "Lihat"): kamera
  // dilepas, dan baru dinyalakan lagi saat halaman ini kembali di depan.
  @override
  void didPushNext() => _releaseCamera();

  @override
  void didPopNext() {
    _loadPending();
    _camera?.start().catchError((Object e) {
      debugPrint('[ScanPage] start kamera gagal: $e');
    });
  }

  Future<void> _openHistory() => Navigator.pushNamed(context, '/history');

  Future<void> _toggleTorch() async {
    try {
      await _camera?.toggleTorch();
      if (mounted) setState(() => globalFlashEnabled = !globalFlashEnabled);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Kamera belum siap, tunggu sebentar.')),
      );
    }
  }

  // ── Server ──────────────────────────────────────────────────────────────

  static const _notFoundSteps = [
    'Pastikan label ini dari DO yang sedang diterima.',
    'Scan ulang dari jarak sekitar 20 cm.',
  ];
  static const _serverSteps = [
    'Scan ulang sekali lagi.',
    'Bila tetap gagal, hubungi IT.',
  ];

  /// Null bila sesi habis (ApiClient sudah mengarahkan ke /login).
  Future<_Outcome?> _scan(String barcode) async {
    final prefs = await SharedPreferences.getInstance();
    final nik = prefs.getString('nik') ?? prefs.getString('email') ?? '';
    debugPrint('[ScanPage] scan barcode=$barcode | nik=$nik');

    // ── ONLINE DULU: coba ambil data dari server ──────────────────────────
    try {
      final uri = Uri.parse(
        '${ApiConstants.baseUrl}/scan/get-labelbox',
      ).replace(queryParameters: {'barcode': barcode});

      debugPrint('[ScanPage] GET → $uri');
      final response = await ApiClient.get(
        uri,
      ).timeout(const Duration(seconds: 15));
      debugPrint('[ScanPage] GET ← ${response.statusCode}');
      debugPrint('[ScanPage]   body: ${response.body}');

      final data = jsonDecode(response.body);
      final labelbox = _extractLabelboxData(data['data']);
      if (data['status'] == true && labelbox != null) {
        if (labelbox['is_scanned']?.toString().toUpperCase() == 'Y') {
          return _Outcome(_Status.duplicate, barcode, data: labelbox);
        }

        final result = await submitLabelbox(
          barcode: barcode,
          nik: nik,
          qty: labelbox['quantity']?.toString() ?? '',
          labelboxData: labelbox,
        );
        if (result.unauthorized) return null;
        if (result.isSuccess) {
          return _Outcome(_Status.success, barcode, data: labelbox);
        }
        if (result.alreadyDone) {
          return _Outcome(_Status.duplicate, barcode, data: labelbox);
        }
        if (result.queuedReason != null) {
          return _Outcome(
            _Status.saved,
            barcode,
            data: labelbox,
            subtitle: result.queuedReason!,
          );
        }
        return _Outcome(
          _Status.failed,
          barcode,
          data: labelbox,
          title: 'Gagal diproses',
          subtitle: result.message,
          steps: _serverSteps,
        );
      }

      final msg = data['message'] as String? ?? 'Data tidak ditemukan';
      debugPrint('[ScanPage] ✗ get-labelbox gagal: $msg');
      return _Outcome(
        _Status.failed,
        barcode,
        title: 'Tidak ditemukan',
        subtitle: msg,
        steps: _notFoundSteps,
      );
    } on UnauthorizedException {
      return null;
    } on ApiResponseException catch (e) {
      debugPrint(
        '[ScanPage] ✗ get-labelbox endpoint return HTML HTTP ${e.statusCode}',
      );
      return _Outcome(
        _Status.failed,
        barcode,
        title: 'Server bermasalah',
        subtitle: 'Endpoint server tidak ditemukan (HTTP ${e.statusCode})',
        steps: _serverSteps,
      );
    } on SocketException catch (e) {
      debugPrint('[ScanPage] ✗ SocketException – offline: $e');
      // Lanjut ke fallback cache di bawah
    } on TimeoutException catch (e) {
      debugPrint('[ScanPage] ✗ Timeout: $e');
      // Lanjut ke fallback cache
    } catch (e) {
      debugPrint('[ScanPage] ✗ Error tidak terduga: $e');
      return _Outcome(
        _Status.failed,
        barcode,
        title: 'Gagal terhubung',
        subtitle: 'Terjadi kesalahan koneksi ke server',
        steps: _serverSteps,
      );
    }

    // ── OFFLINE FALLBACK: simpan barcode ke pending cache ─────────────────
    debugPrint('[ScanPage] Offline – menyimpan barcode ke pending cache');
    await PendingScanService.add(barcode: barcode, nik: nik);
    return _Outcome(
      _Status.saved,
      barcode,
      subtitle: 'Belum terkirim, tidak ada sinyal',
    );
  }

  /// Server bisa balas `data` sebagai objek tunggal ({"id_box_label": ...})
  /// maupun sebagai list ([{"id_box_label": ...}]). Normalisasi keduanya.
  Map<String, dynamic>? _extractLabelboxData(dynamic raw) {
    if (raw is Map<String, dynamic>) return raw;
    if (raw is List && raw.isNotEmpty && raw.first is Map<String, dynamic>) {
      return raw.first as Map<String, dynamic>;
    }
    return null;
  }

  /// Lama menunggu POST sebelum dilanjutkan di latar belakang.
  static const _handoffAfter = Duration(seconds: 12);

  Future<_ScanResult> submitLabelbox({
    required String barcode,
    required String nik,
    required String qty,
    Map<String, dynamic>? labelboxData,
  }) async {
    debugPrint(
      '[ScanPage] submitLabelbox barcode=$barcode | nik=$nik | qty=$qty',
    );

    // ── ONLINE DULU: kirim ke server ─────────────────────────────────────
    try {
      final payload = {'barcode': barcode, 'nik': nik, 'qty': qty};
      debugPrint('[ScanPage] POST scan-labelbox payload: $payload');

      final request = ApiClient.post(
        Uri.parse('${ApiConstants.baseUrl}/scan/scan-labelbox'),
        body: jsonEncode(payload),
      );

      // SAP bisa lambat. Operator tidak ditahan: request tetap berjalan di latar
      // belakang, barcode masuk antrian, dan dibersihkan saat hasilnya sukses.
      final http.Response response;
      try {
        response = await request.timeout(_handoffAfter);
      } on TimeoutException {
        debugPrint(
          '[ScanPage] POST > ${_handoffAfter.inSeconds}s – lanjut di latar belakang',
        );
        await PendingScanService.add(
          barcode: barcode,
          nik: nik,
          qty: qty,
          labelboxData: labelboxData,
        );
        PendingScanService.track(barcode, request);
        return const _ScanResult(
          message: 'Server lambat. Diproses di latar belakang (antrian lokal).',
          queuedReason: 'Server lambat, dikirim di latar belakang',
        );
      }

      debugPrint('[ScanPage] POST ← ${response.statusCode}');
      debugPrint('[ScanPage]   body: ${response.body}');

      final data = _parseResponse(response.body);
      final msg = data['message'] as String? ?? '';

      // SAP selalu mengembalikan success=false; bedakan berhasil/gagal dari message.
      final isSuccess =
          data['success'] == true ||
          data['status'] == true ||
          msg.toLowerCase().contains('berhasil');

      debugPrint('[ScanPage] submitLabelbox isSuccess=$isSuccess | msg=$msg');

      // Barcode ini bisa saja sudah kekirim di percobaan sebelumnya (mis. request
      // sempat timeout di client padahal sudah diproses server). Bersihkan sisa
      // cache lokal untuk barcode ini supaya tidak nyangkut & diulang terus.
      final lowerMsg = msg.toLowerCase();
      final alreadyDone =
          !isSuccess &&
          (lowerMsg.contains('sudah discan') ||
              lowerMsg.contains('sudah diproses'));
      if (alreadyDone) await PendingScanService.remove(barcode);

      return _ScanResult(
        isSuccess: isSuccess,
        alreadyDone: alreadyDone,
        message: msg.isEmpty
            ? (isSuccess
                  ? 'GR berhasil diproses.'
                  : 'Gagal mengirim data ke SAP.')
            : msg,
      );
    } on UnauthorizedException {
      return const _ScanResult(
        message: 'Sesi habis. Silakan login ulang.',
        unauthorized: true,
      );
    } on SocketException catch (e) {
      // ── OFFLINE FALLBACK: simpan ke pending cache ───────────────────────
      debugPrint(
        '[ScanPage] ✗ SocketException – menyimpan ke offline cache: $e',
      );
      await PendingScanService.add(
        barcode: barcode,
        nik: nik,
        qty: qty,
        labelboxData: labelboxData,
      );
      return const _ScanResult(
        message:
            'Tidak ada koneksi. Data disimpan lokal dan akan dikirim saat online.',
        queuedReason: 'Belum terkirim, tidak ada sinyal',
      );
    } on TimeoutException catch (e) {
      debugPrint('[ScanPage] ✗ Timeout: $e');
      await PendingScanService.add(
        barcode: barcode,
        nik: nik,
        qty: qty,
        labelboxData: labelboxData,
      );
      return const _ScanResult(
        message: 'Koneksi timeout. Data disimpan lokal.',
        queuedReason: 'Belum terkirim, koneksi timeout',
      );
    } catch (e) {
      debugPrint('[ScanPage] ✗ Error tidak terduga: $e');
      return const _ScanResult(message: 'Terjadi kesalahan koneksi ke server.');
    }
  }

  /// Coba parse JSON dulu; jika gagal, parse PHP var_dump format sebagai fallback.
  Map<String, dynamic> _parseResponse(String body) {
    try {
      return jsonDecode(body) as Map<String, dynamic>;
    } catch (_) {
      return _parsePhpVarDump(body);
    }
  }

  /// Parse PHP var_dump output menjadi Map.
  /// Mendukung bool, string top-level, dan nested array (dikonversi ke Map[String,String]).
  Map<String, dynamic> _parsePhpVarDump(String body) {
    final result = <String, dynamic>{};

    // bool: ["key"]=> \n  bool(true|false)
    final boolRe = RegExp(r'\["(\w+)"\]=>\s*bool\((true|false)\)');
    for (final m in boolRe.allMatches(body)) {
      result[m.group(1)!] = m.group(2) == 'true';
    }

    // string top-level: ["key"]=> \n  string(N) "value"
    final strRe = RegExp(
      r'\["(\w+)"\]=>\s*string\(\d+\)\s*"((?:[^"\\]|\\.)*)"',
    );
    for (final m in strRe.allMatches(body)) {
      result[m.group(1)!] = m.group(2)!;
    }

    // nested array: ["key"]=> \n  array(N) { ... }
    final arrRe = RegExp(
      r'\["(\w+)"\]=>\s*array\(\d+\)\s*\{([^}]*)\}',
      dotAll: true,
    );
    for (final m in arrRe.allMatches(body)) {
      final key = m.group(1)!;
      final inner = m.group(2)!;
      final nested = <String, String>{};
      final innerStr = RegExp(
        r'\["(\w+)"\]=>\s*string\(\d+\)\s*"((?:[^"\\]|\\.)*)"',
      );
      for (final im in innerStr.allMatches(inner)) {
        nested[im.group(1)!] = im.group(2)!;
      }
      result[key] = nested;
    }

    return result;
  }

  // ── Tampilan ────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _disposeCamera();
      },
      child: Scaffold(
        backgroundColor: AppColors.camera,
        appBar: AppBar(
          title: const Text('Scan Kedatangan'),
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
        body: Column(
          children: [
            Expanded(child: _buildCamera()),
            _buildPanel(context),
          ],
        ),
      ),
    );
  }

  Widget _buildCamera() {
    final overlay = CameraOverlay(
      dimmed: _stopped,
      pill: _stopped
          ? const CameraPill.stopped('Kamera berhenti')
          : _tagHint
          ? const CameraPill.warning(
              'Ini TAG FIFO',
              detail: 'Di sini scan label box-nya',
            )
          : const CameraPill('Arahkan kamera ke QR label box'),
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

  Widget _buildPanel(BuildContext context) {
    final o = _outcome;
    final content = switch (o?.status) {
      null => _readyPanel(),
      _Status.checking => _checkingPanel(o!),
      _Status.success => _successPanel(o!),
      _Status.duplicate => _duplicatePanel(o!),
      _Status.saved => _savedPanel(o!),
      _Status.failed => _failedPanel(o!),
    };
    final failed = o?.status == _Status.failed;
    return ConstrainedBox(
      constraints: BoxConstraints(
        // Kamera berhenti saat gagal, jadi panel boleh lebih tinggi.
        maxHeight: MediaQuery.sizeOf(context).height * (failed ? 0.75 : 0.62),
      ),
      child: SheetSurface(
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Flexible(
                child: SingleChildScrollView(
                  child: Semantics(liveRegion: true, child: content),
                ),
              ),
              // Tombol selalu terlihat, tidak ikut tergulir.
              if (failed)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                  child: FilledButton.icon(
                    onPressed: _resume,
                    icon: const Icon(Icons.refresh_rounded),
                    label: const Text('Scan ulang'),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  String get _countLabel => _countIsToday
      ? 'label box discan hari ini'
      : 'label box discan sejak menu ini dibuka';

  Widget _readyPanel() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 52,
                height: 52,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: AppColors.actionTint,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(
                  '$_count',
                  style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    color: AppColors.action,
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _countLabel,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (_lastScan != null)
                      Text(
                        'Terakhir: $_lastScan',
                        style: const TextStyle(
                          fontSize: 14,
                          color: AppColors.textSecondary,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          if (_pending > 0) ...[
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.only(left: 12, right: 4),
              decoration: BoxDecoration(
                color: AppColors.warningTint,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.cloud_upload_outlined,
                    color: AppColors.warning,
                    size: 20,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      '$_pending scan belum terkirim',
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                        color: AppColors.warningText,
                      ),
                    ),
                  ),
                  _seeButton(),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _seeButton() => TextButton(
    onPressed: _openHistory,
    style: TextButton.styleFrom(foregroundColor: AppColors.warningTextStrong),
    child: const Text('Lihat'),
  );

  Widget _checkingPanel(_Outcome o) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const SizedBox.square(
                dimension: 44,
                child: CircularProgressIndicator(
                  strokeWidth: 5,
                  backgroundColor: AppColors.actionTint,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Memeriksa label box…',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      o.barcode,
                      style: const TextStyle(
                        fontFamily: AppColors.mono,
                        fontSize: 13,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          const Text(
            'Jika server lambat lebih dari 12 detik, scan disimpan di HP dan dikirim di latar belakang.',
            style: TextStyle(
              fontSize: 14,
              height: 1.4,
              color: AppColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _successPanel(_Outcome o) {
    final dn = o.text('id_delivery');
    final supplier = o.text('supplier_name');
    return ResultBody(
      band: ResultBand(
        tone: ResultTone.success,
        icon: Icons.check_rounded,
        title: 'Berhasil discan',
        subtitle: 'Label box diterima server · ${formatHm(o.at)}',
      ),
      children: [
        PartQtyRow(part: o.part, qty: o.qty),
        InfoRows(
          items: [
            InfoItem('ID label box', o.idLabel, mono: true),
            if (dn.isNotEmpty) InfoItem('No. DN', dn, mono: true),
            if (supplier.isNotEmpty) InfoItem('Supplier', supplier),
          ],
        ),
        CountRow(count: '$_count', label: _countLabel),
      ],
    );
  }

  Widget _duplicatePanel(_Outcome o) {
    final by = o.text('scanned_by');
    final at = parseDate(o.data['date_scanned']);
    return ResultBody(
      band: const ResultBand(
        tone: ResultTone.warning,
        icon: Icons.priority_high_rounded,
        title: 'Sudah discan',
        subtitle: 'Label box ini sudah discan sebelumnya',
      ),
      children: [
        PartQtyRow(part: o.part, qty: o.qty),
        InfoRows(
          items: [
            InfoItem('ID label box', o.idLabel, mono: true),
            if (by.isNotEmpty) InfoItem('Discan oleh', by),
            if (at != null) InfoItem('Waktu', formatDmyHm(at)),
          ],
        ),
        const Text(
          'Tidak dikirim ulang ke SAP.',
          style: TextStyle(fontSize: 14, color: AppColors.textSecondary),
        ),
        CountRow(count: '$_count', label: _countLabel),
      ],
    );
  }

  Widget _savedPanel(_Outcome o) {
    final hasData = o.data.isNotEmpty;
    return ResultBody(
      band: ResultBand(
        tone: ResultTone.warning,
        icon: Icons.cloud_upload_outlined,
        title: 'Tersimpan di HP',
        subtitle: o.subtitle,
      ),
      children: [
        if (hasData) PartQtyRow(part: o.part, qty: o.qty),
        InfoRows(
          items: [
            InfoItem(hasData ? 'ID label box' : 'Barcode', o.idLabel, mono: true),
            InfoItem('Waktu scan', formatHm(o.at)),
          ],
        ),
        const NoteBox(
          warning: true,
          child: Text.rich(
            TextSpan(
              text: 'Dikirim otomatis saat ada sinyal. Bisa juga lewat tombol ',
              children: [
                TextSpan(
                  text: 'Kirim',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                TextSpan(text: ' di Beranda.'),
              ],
            ),
            style: TextStyle(fontSize: 14),
          ),
        ),
        CountRow(
          count: '$_pending',
          label: 'scan belum terkirim',
          warning: true,
          trailing: _seeButton(),
        ),
      ],
    );
  }

  Widget _failedPanel(_Outcome o) {
    return ResultBody(
      band: ResultBand(
        tone: ResultTone.danger,
        icon: Icons.close_rounded,
        title: o.title,
        subtitle: o.subtitle,
      ),
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Barcode yang terbaca',
              style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
            ),
            const SizedBox(height: 4),
            Text(
              o.barcode,
              style: const TextStyle(
                fontFamily: AppColors.mono,
                fontSize: 15,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
        NoteBox(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Yang perlu dilakukan',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              for (final (i, step) in o.steps.indexed) Text('${i + 1}. $step'),
            ],
          ),
        ),
        const Text(
          'Kamera berhenti sampai Anda menekan Scan ulang, supaya kesalahan tidak terlewat.',
          style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
        ),
      ],
    );
  }
}

// ─── Scan Result Data ─────────────────────────────────────────────────────────

class _ScanResult {
  final bool isSuccess;
  final String message;

  /// Ditolak karena sudah discan/diproses: request sebelumnya ternyata masuk.
  final bool alreadyDone;

  /// Masuk antrean offline; isinya alasan singkat untuk operator.
  final String? queuedReason;
  final bool unauthorized;

  const _ScanResult({
    this.isSuccess = false,
    required this.message,
    this.alreadyDone = false,
    this.queuedReason,
    this.unauthorized = false,
  });
}
