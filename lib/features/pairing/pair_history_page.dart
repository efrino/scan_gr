import 'package:flutter/material.dart';

import '../../core/services/api_client.dart';
import '../../core/services/tag_fifo_service.dart';
import '../../shared/app_colors.dart';
import '../../shared/widgets/app_drawer.dart';
import 'pair_message.dart';
import 'pair_page.dart' show formatQty;

/// Label box yang dikawinkan akun ini, per hari.
class PairHistoryPage extends StatefulWidget {
  const PairHistoryPage({super.key});

  @override
  State<PairHistoryPage> createState() => _PairHistoryPageState();
}

class _PairHistoryPageState extends State<PairHistoryPage> {
  static final _firstDate = DateTime(2020);

  DateTime _date = DateUtils.dateOnly(DateTime.now());
  TagFifoResult? _result;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final date = _date;
    setState(() => _result = null);
    try {
      final result = await TagFifoService.history(date);
      // Tanggal sudah diganti selagi menunggu: jawaban ini basi.
      if (mounted && date == _date) setState(() => _result = result);
    } on UnauthorizedException {
      return;
    }
  }

  void _setDate(DateTime d) {
    _date = DateUtils.dateOnly(d);
    _load();
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: _firstDate,
      lastDate: DateTime.now(),
    );
    if (picked != null) _setDate(picked);
  }

  bool get _isToday => DateUtils.isSameDay(_date, DateTime.now());

  String get _dateLabel {
    final d = PairMessage.formatDateTime(
      TagFifoService.formatDate(_date),
    ).substring(0, 10);
    return _isToday ? 'Hari ini, $d' : d;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF4F6FB),
      appBar: AppBar(
        title: const Text(
          'Riwayat Pengawinan',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        backgroundColor: AppColors.pairing,
        foregroundColor: Colors.white,
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            tooltip: 'Muat ulang',
            onPressed: _load,
          ),
        ],
      ),
      drawer: const AppDrawer(),
      body: Column(
        children: [
          Material(
            color: Colors.white,
            child: Row(
              children: [
                IconButton(
                  tooltip: 'Hari sebelumnya',
                  icon: const Icon(Icons.chevron_left_rounded, size: 32),
                  onPressed: () => _setDate(DateUtils.addDaysToDate(_date, -1)),
                ),
                Expanded(
                  child: TextButton.icon(
                    onPressed: _pickDate,
                    icon: const Icon(Icons.calendar_today_rounded, size: 18),
                    label: Text(_dateLabel),
                    style: TextButton.styleFrom(
                      foregroundColor: Colors.black87,
                      textStyle: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Hari berikutnya',
                  icon: const Icon(Icons.chevron_right_rounded, size: 32),
                  onPressed: _isToday
                      ? null
                      : () => _setDate(DateUtils.addDaysToDate(_date, 1)),
                ),
              ],
            ),
          ),
          Expanded(child: _buildBody()),
        ],
      ),
    );
  }

  Widget _buildBody() {
    final result = _result;
    if (result == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (result.code != 'OK') {
      return _Empty(
        icon: Icons.cloud_off_rounded,
        title: PairMessage.of(result).title,
        text: switch (result.code) {
          TagFifoResult.network => 'Periksa jaringan, lalu coba lagi.',
          TagFifoResult.serverError => 'Coba lagi, atau hubungi IT.',
          _ => PairMessage.of(result).action,
        },
        onRetry: _load,
      );
    }
    final items = result.items;
    if (items.isEmpty) {
      return const _Empty(
        icon: Icons.link_off_rounded,
        title: 'Belum ada pengawinan',
        text: 'Label box yang Anda kawinkan pada tanggal ini tampil di sini.',
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: items.length + 1,
      itemBuilder: (_, i) => i == 0
          ? Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(
                '${items.length} label box dikawinkan',
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
            )
          : _HistoryTile(item: items[i - 1]),
    );
  }
}

class _HistoryTile extends StatelessWidget {
  final Map<String, dynamic> item;
  const _HistoryTile({required this.item});

  String _text(String key) => item[key]?.toString().trim() ?? '';

  @override
  Widget build(BuildContext context) {
    final at = DateTime.tryParse(_text('paired_at'));
    final time = at == null ? '-' : TimeOfDay.fromDateTime(at).format24();

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.grey.shade300),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _text('material').isEmpty ? '-' : _text('material'),
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                if (_text('job_no').isNotEmpty)
                  Text(
                    'Job ${_text('job_no')}',
                    style: TextStyle(fontSize: 14, color: Colors.grey.shade800),
                  ),
                const SizedBox(height: 2),
                Text(
                  _text('id_box_label'),
                  style: TextStyle(fontSize: 13, color: Colors.grey.shade700),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                time,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '${formatQty(item['quantity'])} pcs',
                style: TextStyle(fontSize: 14, color: Colors.grey.shade800),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

extension on TimeOfDay {
  String format24() =>
      '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';
}

class _Empty extends StatelessWidget {
  final IconData icon;
  final String title;
  final String text;
  final VoidCallback? onRetry;

  const _Empty({
    required this.icon,
    required this.title,
    required this.text,
    this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: Column(
          children: [
            Icon(icon, size: 56, color: Colors.grey.shade500),
            const SizedBox(height: 16),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 6),
            Text(
              text,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 15, color: Colors.grey.shade800),
            ),
            if (onRetry != null) ...[
              const SizedBox(height: 20),
              FilledButton(
                onPressed: onRetry,
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.pairing,
                ),
                child: const Text('Coba Lagi'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
