import 'package:flutter/material.dart';

import '../../core/services/api_client.dart';
import '../../core/services/tag_fifo_service.dart';
import '../../shared/app_colors.dart';
import '../../shared/format.dart';
import '../../shared/widgets/app_drawer.dart';
import '../../shared/widgets/result_panel.dart';
import 'pair_message.dart';

/// Label box yang dicocokkan akun ini, per hari.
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Riwayat Pencocokan'),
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
          Container(
            color: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              children: [
                _DayButton(
                  tooltip: 'Hari sebelumnya',
                  icon: Icons.chevron_left_rounded,
                  onPressed: () => _setDate(DateUtils.addDaysToDate(_date, -1)),
                ),
                Expanded(
                  child: InkWell(
                    onTap: _pickDate,
                    borderRadius: BorderRadius.circular(12),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Column(
                        children: [
                          Text(
                            _isToday ? 'Hari ini' : weekdayName(_date),
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            formatLongDate(_date),
                            style: const TextStyle(
                              fontSize: 13,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                _DayButton(
                  tooltip: 'Hari berikutnya',
                  icon: Icons.chevron_right_rounded,
                  onPressed: _isToday
                      ? null
                      : () => _setDate(DateUtils.addDaysToDate(_date, 1)),
                ),
              ],
            ),
          ),
          const Divider(color: AppColors.border),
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
      return StateMessage(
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
    final items = [...result.items]
      ..sort((a, b) {
        final ta = parseDate(a['paired_at']), tb = parseDate(b['paired_at']);
        if (ta == null || tb == null) return 0;
        return tb.compareTo(ta);
      });
    if (items.isEmpty) {
      return const StateMessage(
        icon: Icons.link_off_rounded,
        title: 'Belum ada pencocokan',
        text: 'Label box yang Anda cocokkan pada tanggal ini tampil di sini.',
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
        itemCount: items.length + 1,
        separatorBuilder: (_, _) => const SizedBox(height: 10),
        itemBuilder: (_, i) => i == 0
            ? SectionLabel('${items.length} label box dicocokkan')
            : _HistoryTile(item: items[i - 1]),
      ),
    );
  }
}

class _DayButton extends StatelessWidget {
  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;

  const _DayButton({required this.tooltip, required this.icon, this.onPressed});

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      icon: Icon(icon),
      style: IconButton.styleFrom(
        fixedSize: const Size.square(44),
        foregroundColor: AppColors.textStrong,
        disabledForegroundColor: const Color(0xFF98A2B3),
        backgroundColor: enabled ? Colors.white : const Color(0xFFF9FAFB),
        side: BorderSide(
          color: enabled ? AppColors.borderInput : AppColors.divider,
          width: 1.5,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }
}

class _HistoryTile extends StatelessWidget {
  final Map<String, dynamic> item;
  const _HistoryTile({required this.item});

  String _text(String key) => item[key]?.toString().trim() ?? '';

  @override
  Widget build(BuildContext context) {
    final at = parseDate(item['paired_at']);
    final job = _text('job_no');
    final lokasi = _text('lokasi');
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  _text('material').isEmpty ? '-' : _text('material'),
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Text(
                at == null ? '-' : formatHm(at),
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: AppColors.textSecondary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            [
              if (job.isNotEmpty) 'Job $job',
              '${formatQty(item['quantity'])} pcs',
            ].join(' · '),
            style: const TextStyle(fontSize: 13, color: AppColors.textStrong),
          ),
          const SizedBox(height: 4),
          Text(
            _text('id_box_label'),
            style: const TextStyle(
              fontFamily: AppColors.mono,
              fontSize: 12,
              color: AppColors.textSecondary,
            ),
          ),
          if (lokasi.isNotEmpty) ...[
            const SizedBox(height: 8),
            StatusChip.neutral('Simpan di $lokasi'),
          ],
        ],
      ),
    );
  }
}
