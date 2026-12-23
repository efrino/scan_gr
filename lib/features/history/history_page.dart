import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/constants/api_constants.dart';
import '../../core/services/api_client.dart';
import '../../core/services/pending_scan_service.dart';
import '../../shared/app_colors.dart';
import '../../shared/app_theme.dart';
import '../../shared/format.dart';
import '../../shared/widgets/app_drawer.dart';
import '../../shared/widgets/result_panel.dart';

class HistoryPage extends StatefulWidget {
  const HistoryPage({super.key});

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

enum _Filter { all, sent, pending }

class _HistoryPageState extends State<HistoryPage> {
  String _nik = '';
  bool _isLoading = true;
  bool _hasError = false;
  String _errorMessage = '';
  DateTimeRange? _selectedDateRange;
  List<Map<String, dynamic>> _history = [];
  _Filter _filter = _Filter.all;

  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    setState(() {
      _isLoading = true;
      _hasError = false;
    });

    final prefs = await SharedPreferences.getInstance();
    _nik = prefs.getString('nik') ?? prefs.getString('email') ?? '';
    // Coba kirim pending sebelum menampilkan riwayat
    await PendingScanService.syncAll();
    await _fetchHistory();
  }

  Future<void> _fetchHistory() async {
    try {
      final uri = Uri.parse(
        '${ApiConstants.baseUrl}/scan/history',
      ).replace(queryParameters: {'nik': _nik});

      debugPrint('[HistoryPage] GET → $uri');
      final response = await ApiClient.get(uri);
      debugPrint('[HistoryPage] GET ← ${response.statusCode}');
      debugPrint('[HistoryPage]   body: ${response.body}');

      final data = jsonDecode(response.body);
      if (data['status'] == true && data['data'] is List) {
        final apiItems = List<Map<String, dynamic>>.from(data['data']);
        debugPrint('[HistoryPage] ✓ ${apiItems.length} item dari server');

        // Merge dengan pending cache lokal
        final pending = await PendingScanService.getAll();
        final pendingBarcodes = pending
            .map((e) => e['barcode'] as String? ?? '')
            .toSet();
        final apiLabels = apiItems
            .map((e) => e['id_box_label']?.toString() ?? '')
            .toSet();

        // Tandai API items yang juga ada di cache (sedang dalam antrian)
        final merged = apiItems.map((item) {
          final label = item['id_box_label']?.toString() ?? '';
          if (pendingBarcodes.contains(label)) {
            return Map<String, dynamic>.from(item)..['is_pending'] = true;
          }
          return item;
        }).toList();

        // Tambahkan pending items yang belum muncul di API (edge case)
        for (final p in pending) {
          final barcode = p['barcode'] as String? ?? '';
          if (!apiLabels.contains(barcode)) {
            merged.add(Map<String, dynamic>.from(p));
          }
        }

        debugPrint(
          '[HistoryPage] total setelah merge: ${merged.length} item (pending cache: ${pending.length})',
        );

        setState(() {
          _history = merged;
          _isLoading = false;
        });
      } else {
        debugPrint('[HistoryPage] ✗ status bukan true atau data bukan list');
        setState(() {
          _isLoading = false;
          _hasError = true;
          _errorMessage =
              data['message']?.toString() ?? 'Gagal memuat riwayat scan';
        });
      }
    } on UnauthorizedException {
      debugPrint('[HistoryPage] ✗ 401 Unauthorized – sudah redirect ke login');
      return;
    } on ApiResponseException catch (e) {
      debugPrint('[HistoryPage] ✗ Server return non-JSON HTTP ${e.statusCode}');
      setState(() {
        _isLoading = false;
        _hasError = true;
        _errorMessage =
            'Endpoint tidak ditemukan di server (HTTP ${e.statusCode}). Hubungi IT.';
      });
    } catch (e) {
      debugPrint('[HistoryPage] ✗ Error: $e');
      setState(() {
        _isLoading = false;
        _hasError = true;
        _errorMessage = 'Gagal koneksi ke server. Periksa jaringan.';
      });
    }
  }

  // ── Filter helpers ────────────────────────────────────────────────────────

  static bool _isPending(Map<String, dynamic> e) =>
      e['is_pending'] == true || e['is_scanned'] != 'Y';

  /// Waktu yang ditampilkan: kapan discan, atau kapan disimpan bila belum terkirim.
  static DateTime? _when(Map<String, dynamic> e) =>
      (parseDate(e['date_scanned']) ?? parseDate(e['cached_at']))?.toLocal();

  /// Pencarian dan tanggal, sebelum dipilah per status.
  List<Map<String, dynamic>> get _searched {
    var list = _history.toList();

    if (_searchQuery.isNotEmpty) {
      final q = _searchQuery.toLowerCase();
      list = list.where((item) {
        return [
          'supplier_name',
          'no_po',
          'material',
          'id_box_label',
          'id_delivery',
          'barcode',
          'nopol',
        ].any((k) => (item[k]?.toString().toLowerCase() ?? '').contains(q));
      }).toList();
    }

    final range = _selectedDateRange;
    if (range != null) {
      final start = DateUtils.dateOnly(range.start);
      final end = DateUtils.dateOnly(range.end);
      list = list.where((item) {
        final d = parseDate(item['delivery_date']);
        if (d == null) return true;
        final date = DateUtils.dateOnly(d);
        return !date.isBefore(start) && !date.isAfter(end);
      }).toList();
    }

    list.sort((a, b) {
      final ta = _when(a), tb = _when(b);
      if (ta == null) return 1;
      if (tb == null) return -1;
      return tb.compareTo(ta);
    });
    return list;
  }

  Future<void> _selectDateRange() async {
    // Kalau kolom cari masih fokus, keyboard muncul lagi setelah pemilih ditutup.
    FocusManager.instance.primaryFocus?.unfocus();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 365)),
      initialDateRange: _selectedDateRange,
      helpText: 'Tanggal delivery',
    );
    if (picked != null) setState(() => _selectedDateRange = picked);
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Riwayat Kedatangan'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            tooltip: 'Muat ulang',
            onPressed: _loadData,
          ),
        ],
      ),
      drawer: const AppDrawer(),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _hasError
          ? StateMessage(
              icon: Icons.wifi_off_rounded,
              title: 'Riwayat tidak bisa dimuat',
              text: _errorMessage,
              onRetry: _loadData,
            )
          : _buildContent(),
    );
  }

  Widget _buildContent() {
    final searched = _searched;
    final sent = searched.where((e) => !_isPending(e)).length;
    final pending = searched.length - sent;
    final shown = switch (_filter) {
      _Filter.all => searched,
      _Filter.sent => searched.where((e) => !_isPending(e)).toList(),
      _Filter.pending => searched.where(_isPending).toList(),
    };

    return Column(
      children: [
        Container(
          color: Colors.white,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _searchController,
                      onChanged: (val) => setState(() => _searchQuery = val),
                      onTapOutside: (_) =>
                          FocusManager.instance.primaryFocus?.unfocus(),
                      style: const TextStyle(fontSize: 16),
                      decoration: InputDecoration(
                        hintText: 'Cari part, PO, DN',
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                          vertical: 13,
                        ),
                        prefixIcon: const Icon(Icons.search_rounded),
                        suffixIcon: _searchQuery.isEmpty
                            ? null
                            : IconButton(
                                tooltip: 'Hapus pencarian',
                                icon: const Icon(Icons.close_rounded),
                                onPressed: () {
                                  _searchController.clear();
                                  setState(() => _searchQuery = '');
                                },
                              ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  _DateButton(
                    range: _selectedDateRange,
                    onPick: _selectDateRange,
                    onClear: () => setState(() => _selectedDateRange = null),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _FilterChip(
                      label: 'Semua · ${searched.length}',
                      selected: _filter == _Filter.all,
                      color: AppColors.textStrong,
                      onTap: () => setState(() => _filter = _Filter.all),
                    ),
                    const SizedBox(width: 8),
                    _FilterChip(
                      label: 'Terkirim · $sent',
                      selected: _filter == _Filter.sent,
                      color: AppColors.success,
                      onTap: () => setState(() => _filter = _Filter.sent),
                    ),
                    const SizedBox(width: 8),
                    _FilterChip(
                      label: 'Belum · $pending',
                      selected: _filter == _Filter.pending,
                      color: AppColors.warning,
                      onTap: () => setState(() => _filter = _Filter.pending),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const Divider(color: AppColors.border),
        Expanded(child: _buildList(shown)),
      ],
    );
  }

  Widget _buildList(List<Map<String, dynamic>> data) {
    if (data.isEmpty) {
      return const StateMessage(
        icon: Icons.inbox_outlined,
        title: 'Belum ada riwayat scan',
        text: 'Label box yang Anda scan tampil di sini.',
      );
    }

    // Dikelompokkan per hari, terbaru dulu.
    final now = DateTime.now();
    final rows = <Widget>[];
    DateTime? day;
    var first = true;
    for (final item in data) {
      final at = _when(item);
      final d = at == null ? null : DateUtils.dateOnly(at);
      if (first || d != day) {
        rows.add(
          Padding(
            padding: EdgeInsets.only(top: first ? 0 : 8, bottom: 2),
            child: SectionLabel(_dayLabel(d, now)),
          ),
        );
        day = d;
        first = false;
      }
      rows.add(
        _HistoryCard(item: item, onTap: () => _showDetail(item)),
      );
    }

    return RefreshIndicator(
      onRefresh: _loadData,
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
        itemCount: rows.length,
        separatorBuilder: (_, _) => const SizedBox(height: 10),
        itemBuilder: (_, i) => rows[i],
      ),
    );
  }

  String _dayLabel(DateTime? d, DateTime now) {
    if (d == null) return 'Tanpa tanggal';
    if (isSameDay(d, now)) return 'Hari ini · ${formatShortDate(d)}';
    if (isSameDay(d, now.subtract(const Duration(days: 1)))) {
      return 'Kemarin · ${formatShortDate(d)}';
    }
    return formatShortDate(d);
  }

  void _showDetail(Map<String, dynamic> item) {
    String text(String k) => item[k]?.toString().trim() ?? '';
    final pending = _isPending(item);
    final scannedAt = parseDate(item['date_scanned']);
    final delivery = parseDate(item['delivery_date']);

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => SheetSurface(
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: AppColors.borderInput,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Detail riwayat',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    pending
                        ? const StatusChip.warning('Belum terkirim')
                        : const StatusChip.success('Terkirim'),
                  ],
                ),
                const SizedBox(height: 14),
                PartQtyRow(
                  part: text('material').isEmpty ? text('barcode') : text('material'),
                  qty: formatQty(item['quantity'] ?? item['qty']),
                ),
                const SizedBox(height: 14),
                _DetailSection(
                  title: 'Label',
                  items: [
                    InfoItem(
                      'ID label box',
                      text('id_box_label').isEmpty
                          ? text('barcode')
                          : text('id_box_label'),
                      mono: true,
                    ),
                    InfoItem('No. DN', text('id_delivery'), mono: true),
                    InfoItem('No. PO', text('no_po')),
                    InfoItem('Supplier', text('supplier_name')),
                  ],
                ),
                _DetailSection(
                  title: 'Material',
                  items: [
                    InfoItem('Deskripsi', text('part_desc')),
                    InfoItem(
                      'Tgl delivery',
                      delivery == null ? '' : formatDmy(delivery),
                    ),
                  ],
                ),
                _DetailSection(
                  title: 'Scan',
                  items: [
                    if (text('nopol').isNotEmpty)
                      InfoItem('Nopol truck', text('nopol')),
                    InfoItem('Discan oleh', text('scanned_by')),
                    InfoItem(
                      'Waktu scan',
                      scannedAt == null ? '' : formatDmyHm(scannedAt),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                OutlinedButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Tutup'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DetailSection extends StatelessWidget {
  final String title;
  final List<InfoItem> items;

  const _DetailSection({required this.title, required this.items});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: AppColors.divider)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title.toUpperCase(),
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: AppColors.textSecondary,
              letterSpacing: 0.7,
            ),
          ),
          const SizedBox(height: 8),
          InfoRows(items: items),
        ],
      ),
    );
  }
}

class _DateButton extends StatelessWidget {
  final DateTimeRange? range;
  final VoidCallback onPick;
  final VoidCallback onClear;

  const _DateButton({
    required this.range,
    required this.onPick,
    required this.onClear,
  });

  @override
  Widget build(BuildContext context) {
    final r = range;
    final active = r != null;
    final label = r == null
        ? 'Tanggal'
        : isSameDay(r.start, r.end)
        ? '${two(r.start.day)}-${two(r.start.month)}'
        : '${two(r.start.day)}-${two(r.start.month)} – ${two(r.end.day)}-${two(r.end.month)}';
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        OutlinedButton.icon(
          onPressed: onPick,
          icon: const Icon(Icons.calendar_today_outlined, size: 18),
          label: Text(label),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(0, 48),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            foregroundColor: active ? AppColors.action : AppColors.textStrong,
            backgroundColor: active ? AppColors.actionTint : Colors.white,
            side: BorderSide(
              color: active ? AppColors.actionBorder : AppColors.borderInput,
              width: 1.5,
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            textStyle: const TextStyle(
              fontFamily: appFont,
              fontSize: 14,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
        if (active)
          IconButton(
            tooltip: 'Hapus filter tanggal',
            onPressed: onClear,
            icon: const Icon(Icons.close_rounded),
          ),
      ],
    );
  }
}

class _FilterChip extends StatelessWidget {
  final String label;
  final bool selected;
  final Color color;
  final VoidCallback onTap;

  const _FilterChip({
    required this.label,
    required this.selected,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? AppColors.action : Colors.white,
      shape: StadiumBorder(
        side: selected
            ? BorderSide.none
            : const BorderSide(color: AppColors.borderInput, width: 1.5),
      ),
      child: InkWell(
        onTap: onTap,
        customBorder: const StadiumBorder(),
        child: Container(
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          alignment: Alignment.center,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: selected ? Colors.white : color,
            ),
          ),
        ),
      ),
    );
  }
}

class _HistoryCard extends StatelessWidget {
  final Map<String, dynamic> item;
  final VoidCallback onTap;

  const _HistoryCard({required this.item, required this.onTap});

  @override
  Widget build(BuildContext context) {
    String text(String k) => item[k]?.toString().trim() ?? '';
    final pending = _HistoryPageState._isPending(item);
    final at = _HistoryPageState._when(item);
    final qty = item['quantity'] ?? item['qty'];
    final meta = [
      if (qty != null && '$qty'.isNotEmpty) '${formatQty(qty)} pcs',
      if (text('nopol').isNotEmpty) text('nopol'),
      if (text('supplier_name').isNotEmpty) text('supplier_name'),
      if (at != null) formatHm(at),
    ].join(' · ');

    return Material(
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: AppColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      text('material').isEmpty ? '-' : text('material'),
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  pending
                      ? const StatusChip.warning('Belum terkirim')
                      : const StatusChip.success('Terkirim'),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                text('id_box_label').isEmpty
                    ? text('barcode')
                    : text('id_box_label'),
                style: const TextStyle(
                  fontFamily: AppColors.mono,
                  fontSize: 12,
                  color: AppColors.textSecondary,
                ),
              ),
              if (meta.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  meta,
                  style: const TextStyle(
                    fontSize: 13,
                    color: AppColors.textStrong,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
