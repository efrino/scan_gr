import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/constants/api_constants.dart';
import '../../core/services/api_client.dart';
import '../../core/services/pending_scan_service.dart';
import '../../core/services/tag_fifo_service.dart';
import '../../shared/app_colors.dart';
import '../../shared/app_theme.dart';
import '../../shared/format.dart';
import '../../shared/widgets/app_drawer.dart';
import '../../shared/widgets/result_panel.dart';
import '../scan/scan_page.dart' show ScanPageArgs, scannedSinceHistory;
import 'scan_choice_card.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

enum _Kind { sent, pending, paired }

/// Satu baris "Aktivitas terakhir".
class _Activity {
  final String title;
  final String meta;
  final DateTime? at;
  final _Kind kind;
  const _Activity(this.title, this.meta, this.at, this.kind);
}

class _HomePageState extends State<HomePage> {
  static const _activityCount = 5;

  String _username = 'User';
  String _nik = '';
  bool _loadingHistory = true;
  bool _syncing = false;
  List<Map<String, dynamic>> _pendingItems = [];
  String _appVersion = '';

  /// Null bila belum diketahui (belum dimuat, offline, atau fitur belum aktif).
  int? _arrivedToday;
  int? _pairedToday;

  int? get _todayCount => _arrivedToday == null
      ? null
      : _arrivedToday! + scannedSinceHistory;

  /// Label box yang sudah discan, terbaru dulu.
  List<Map<String, dynamic>> _arrivals = [];
  List<Map<String, dynamic>> _pairs = [];

  @override
  void initState() {
    super.initState();
    PendingScanService.changes.addListener(_reloadPending);
    PendingScanService.startAutoSync();
    _init();
    PackageInfo.fromPlatform().then((p) {
      if (!mounted) return;
      setState(() => _appVersion = 'v${p.version} (${p.buildNumber})');
    });
  }

  Future<void> _init() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _username = prefs.getString('username') ?? 'User';
      _nik = prefs.getString('nik') ?? prefs.getString('email') ?? '';
    });
    _fetchPairedToday();
    await _syncPending();
    await _fetchHistory();
  }

  Future<void> _fetchPairedToday() async {
    try {
      final result = await TagFifoService.history(DateTime.now());
      if (mounted && result.code == 'OK') {
        setState(() {
          _pairs = result.items;
          _pairedToday = result.items.length;
        });
      }
    } on UnauthorizedException {
      return;
    }
  }

  Future<void> _refresh() async {
    _fetchPairedToday();
    await _fetchHistory();
  }

  Future<void> _open(String route) async {
    final latest = _arrivals.firstOrNull;
    final at = parseDate(latest?['date_scanned']);
    await Navigator.pushNamed(
      context,
      route,
      arguments: route == '/scan'
          ? ScanPageArgs(
              todayCount: _todayCount,
              lastScan: latest == null || at == null
                  ? null
                  : '${latest['material'] ?? '-'} · ${formatWhen(at)}',
            )
          : null,
    );
    if (!mounted) return;
    _fetchPairedToday();
    await _syncPending();
    if (mounted) _fetchHistory();
  }

  @override
  void dispose() {
    PendingScanService.changes.removeListener(_reloadPending);
    PendingScanService.stopAutoSync();
    super.dispose();
  }

  /// Antrian berubah dari luar (sync otomatis / POST latar belakang selesai).
  Future<void> _reloadPending() async {
    final items = await PendingScanService.getAll();
    if (mounted) setState(() => _pendingItems = items);
  }

  // ── Sync pending scans ────────────────────────────────────────────────────
  Future<void> _syncPending() async {
    final items = await PendingScanService.getAll();
    if (mounted) setState(() => _pendingItems = items);
    if (items.isEmpty) return;

    if (mounted) setState(() => _syncing = true);
    final synced = await PendingScanService.syncAll();
    final remaining = await PendingScanService.getAll();
    if (!mounted) return;
    setState(() {
      _pendingItems = remaining;
      _syncing = false;
    });
    if (synced > 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppColors.success,
          content: Row(
            children: [
              const Icon(Icons.cloud_done_rounded, color: Colors.white),
              const SizedBox(width: 10),
              Text(
                '$synced scan berhasil terkirim',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ],
          ),
        ),
      );
    }
  }

  // ── Fetch history ─────────────────────────────────────────────────────────
  Future<void> _fetchHistory() async {
    setState(() => _loadingHistory = true);

    try {
      final uri = Uri.parse(
        '${ApiConstants.baseUrl}/scan/history',
      ).replace(queryParameters: {'nik': _nik});

      debugPrint('[HomePage] GET → $uri');
      final response = await ApiClient.get(uri);
      debugPrint('[HomePage] GET ← ${response.statusCode}');
      debugPrint('[HomePage]   body: ${response.body}');

      final data = jsonDecode(response.body);
      if (data['status'] == true && data['data'] is List) {
        final all = List<Map<String, dynamic>>.from(data['data']);
        debugPrint('[HomePage] ✓ ${all.length} item history diterima');
        _setArrivals(all);
      } else {
        debugPrint('[HomePage] ✗ status bukan true atau data bukan list');
      }
    } on UnauthorizedException {
      debugPrint('[HomePage] ✗ 401 – sudah redirect ke login');
      return; // Sesi tidak valid — sudah redirect ke login
    } on ApiResponseException catch (e) {
      debugPrint(
        '[HomePage] ✗ Server return non-JSON (HTML?) HTTP ${e.statusCode}',
      );
    } catch (e) {
      debugPrint('[HomePage] ✗ Error _fetchHistory: $e');
      // Biarkan kosong; user bisa lihat semua di halaman Riwayat
    }

    if (mounted) setState(() => _loadingHistory = false);
  }

  void _setArrivals(List<Map<String, dynamic>> all) {
    final scanned = [
      for (final e in all)
        if (e['is_scanned'] == 'Y' && parseDate(e['date_scanned']) != null) e,
    ];
    scanned.sort(
      (a, b) => parseDate(
        b['date_scanned'],
      )!.compareTo(parseDate(a['date_scanned'])!),
    );
    final now = DateTime.now();
    _arrivals = scanned;
    scannedSinceHistory = 0;
    _arrivedToday = scanned
        .where((e) => isSameDay(parseDate(e['date_scanned'])!, now))
        .length;
  }

  List<_Activity> get _activities {
    final pendingIds = {
      for (final p in _pendingItems) p['barcode']?.toString() ?? '',
    };
    final list = <_Activity>[
      for (final p in _pendingItems)
        _Activity(
          (p['material'] ?? p['barcode'] ?? '-').toString(),
          _meta(
            'Kedatangan',
            '${p['qty'] ?? ''}'.isNotEmpty ? p['qty'] : p['quantity'],
            parseDate(p['cached_at']),
          ),
          parseDate(p['cached_at'])?.toLocal(),
          _Kind.pending,
        ),
      for (final a in _arrivals.take(_activityCount))
        if (!pendingIds.contains(a['id_box_label']?.toString()))
          _Activity(
            (a['material'] ?? '-').toString(),
            _meta('Kedatangan', a['quantity'], parseDate(a['date_scanned'])),
            parseDate(a['date_scanned']),
            _Kind.sent,
          ),
      for (final p in _pairs)
        _Activity(
          (p['material'] ?? '-').toString(),
          [
            'Pencocokan',
            if ((p['lokasi'] ?? '').toString().isNotEmpty)
              'Simpan di ${p['lokasi']}'
            else if ((p['job_no'] ?? '').toString().isNotEmpty)
              'Job ${p['job_no']}',
            if (parseDate(p['paired_at']) case final at?) formatWhen(at),
          ].join(' · '),
          parseDate(p['paired_at']),
          _Kind.paired,
        ),
    ];
    list.sort((a, b) {
      if (a.at == null) return 1;
      if (b.at == null) return -1;
      return b.at!.compareTo(a.at!);
    });
    return list.take(_activityCount).toList();
  }

  String _meta(String kind, dynamic qty, DateTime? at) => [
    kind,
    if (qty != null && '$qty'.isNotEmpty) '${formatQty(qty)} pcs',
    if (at != null) formatWhen(at.toLocal()),
  ].join(' · ');

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 4,
        title: Row(
          children: [
            Container(
              width: 30,
              height: 30,
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Image.asset('assets/images/ico.png', fit: BoxFit.contain),
            ),
            const SizedBox(width: 12),
            const Text('GR Scanner'),
          ],
        ),
        actions: [
          Semantics(
            label: 'Akun: $_username',
            child: Container(
              width: 36,
              height: 36,
              margin: const EdgeInsets.only(right: 12),
              alignment: Alignment.center,
              decoration: const BoxDecoration(
                color: AppColors.navyRaised,
                shape: BoxShape.circle,
              ),
              child: ExcludeSemantics(
                child: Text(
                  initials(_username),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
      drawer: const AppDrawer(),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
          children: [
            Text(
              'Halo, $_username',
              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 2),
            Text(
              formatLongDate(DateTime.now()),
              style: const TextStyle(
                fontSize: 14,
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: 16),

            if (_pendingItems.isNotEmpty) ...[
              _PendingBanner(
                count: _pendingItems.length,
                syncing: _syncing,
                onSend: () async {
                  await _syncPending();
                  if (mounted) _fetchHistory();
                },
              ),
              const SizedBox(height: 16),
            ],

            const Text(
              'Pilih pekerjaan',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w500,
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: 12),
            ScanChoiceCard(
              title: 'Scan Kedatangan',
              description: 'Barang datang dari supplier',
              icon: Icons.local_shipping_outlined,
              footer: _todayCount == null
                  ? null
                  : '$_todayCount label box hari ini',
              onTap: () => _open('/scan'),
            ),
            const SizedBox(height: 12),
            ScanChoiceCard(
              title: 'Scan Pencocokan',
              description: 'Label box + TAG FIFO',
              icon: Icons.link_rounded,
              footer: _pairedToday == null
                  ? null
                  : '$_pairedToday dicocokkan hari ini',
              onTap: () => _open('/pair'),
            ),
            const SizedBox(height: 16),

            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Aktivitas terakhir',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: () => Navigator.pushNamed(context, '/history'),
                  style: TextButton.styleFrom(
                    foregroundColor: AppColors.action,
                    textStyle: const TextStyle(
                      fontFamily: appFont,
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  child: const Text('Lihat semua'),
                ),
              ],
            ),
            _buildActivities(),
            if (_appVersion.isNotEmpty) ...[
              const SizedBox(height: 20),
              Text(
                'GR Scanner $_appVersion',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildActivities() {
    final items = _activities;
    if (_loadingHistory && items.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 32),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: items.isEmpty
          ? const Padding(
              padding: EdgeInsets.symmetric(vertical: 28, horizontal: 16),
              child: Text(
                'Belum ada scan',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 15,
                  color: AppColors.textSecondary,
                ),
              ),
            )
          : Column(
              children: [
                for (final (i, a) in items.indexed) ...[
                  if (i > 0) const Divider(),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                a.title,
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                a.meta,
                                style: const TextStyle(
                                  fontSize: 13,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        switch (a.kind) {
                          _Kind.sent => const StatusChip.success('Terkirim'),
                          _Kind.pending => const StatusChip.warning(
                            'Belum terkirim',
                          ),
                          _Kind.paired => const StatusChip.success('Dicocokkan'),
                        },
                      ],
                    ),
                  ),
                ],
              ],
            ),
    );
  }
}

class _PendingBanner extends StatelessWidget {
  final int count;
  final bool syncing;
  final VoidCallback onSend;

  const _PendingBanner({
    required this.count,
    required this.syncing,
    required this.onSend,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
      decoration: BoxDecoration(
        color: AppColors.warningTint,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.warningBorder),
      ),
      child: Row(
        children: [
          const Icon(Icons.cloud_upload_outlined, color: AppColors.warning),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$count scan belum terkirim',
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: AppColors.warningText,
                  ),
                ),
                const Text(
                  'Tersimpan di HP, kirim saat ada sinyal.',
                  style: TextStyle(fontSize: 13, color: AppColors.warningText),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          FilledButton(
            onPressed: syncing ? null : onSend,
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.warning,
              disabledBackgroundColor: AppColors.warningBorder,
              minimumSize: const Size(0, 44),
              padding: const EdgeInsets.symmetric(horizontal: 16),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
              textStyle: const TextStyle(
                fontFamily: appFont,
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
            ),
            child: syncing
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(
                      color: Colors.white,
                      strokeWidth: 2.5,
                    ),
                  )
                : const Text('Kirim'),
          ),
        ],
      ),
    );
  }
}
