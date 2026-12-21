import 'package:flutter/material.dart';

import '../app_colors.dart';

/// Warna hasil scan: hijau berhasil, merah gagal, oranye perlu perhatian.
enum ResultTone {
  success(AppColors.success, AppColors.onSuccessMuted),
  danger(AppColors.danger, AppColors.onDangerMuted),
  warning(AppColors.warning, AppColors.onWarningMuted);

  const ResultTone(this.color, this.onMuted);
  final Color color;
  final Color onMuted;
}

/// Pita warna penuh di atas lembar hasil: ikon, judul singkat, keterangan.
class ResultBand extends StatelessWidget {
  final ResultTone tone;
  final IconData icon;
  final String title;
  final String? subtitle;

  const ResultBand({
    super.key,
    required this.tone,
    required this.icon,
    required this.title,
    this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      color: tone.color,
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
      child: Row(
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: const BoxDecoration(
              color: Colors.white,
              shape: BoxShape.circle,
            ),
            child: Icon(icon, color: tone.color, size: 32, weight: 700),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 24,
                    height: 28 / 24,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (subtitle != null && subtitle!.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle!,
                    style: TextStyle(color: tone.onMuted, fontSize: 15),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Pita hasil + isinya, dipakai di panel bawah kamera maupun bottom sheet.
class ResultBody extends StatelessWidget {
  final ResultBand band;
  final List<Widget> children;

  const ResultBody({super.key, required this.band, required this.children});

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        band,
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: spaced(children, 12),
          ),
        ),
      ],
    );
  }
}

List<Widget> spaced(List<Widget> children, double gap) => [
  for (final (i, w) in children.indexed) ...[
    if (i > 0) SizedBox(height: gap),
    w,
  ],
];

/// Permukaan putih bersudut atas 24 px.
class SheetSurface extends StatelessWidget {
  final Widget child;
  const SheetSurface({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }
}

/// Lembar hasil modal. Lembar gagal tidak bisa ditutup tanpa memilih tombol.
Future<T?> showResultSheet<T>(
  BuildContext context, {
  required Widget child,
  bool dismissible = true,
}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    isDismissible: dismissible,
    enableDrag: dismissible,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black54,
    builder: (_) => SheetSurface(
      child: SafeArea(top: false, child: SingleChildScrollView(child: child)),
    ),
  );
}

/// Nomor part besar di kiri, qty di kanan.
class PartQtyRow extends StatelessWidget {
  final String part;
  final String qty;

  const PartQtyRow({super.key, required this.part, this.qty = ''});

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Expanded(
          child: Text(
            part,
            style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
          ),
        ),
        if (qty.isNotEmpty && qty != '-')
          Text(
            '$qty pcs',
            style: const TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w700,
              color: AppColors.textStrong,
            ),
          ),
      ],
    );
  }
}

class InfoItem {
  final String label;
  final String value;
  final bool mono;
  final Widget? child;

  const InfoItem(this.label, this.value, {this.mono = false}) : child = null;
  const InfoItem.custom(this.label, Widget this.child)
    : value = '',
      mono = false;
}

/// Pasangan keterangan–nilai, seperti `<dl>`.
class InfoRows extends StatelessWidget {
  final List<InfoItem> items;
  final double labelWidth;

  const InfoRows({super.key, required this.items, this.labelWidth = 92});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: spaced([
        for (final item in items)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: labelWidth,
                child: Text(
                  item.label,
                  style: const TextStyle(
                    fontSize: 14,
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child:
                    item.child ??
                    Text(
                      item.value.isEmpty ? '-' : item.value,
                      // 12 px: ID label box (29 karakter) muat satu baris di layar 360 dp.
                      style: item.mono
                          ? const TextStyle(
                              fontFamily: AppColors.mono,
                              fontSize: 12,
                              letterSpacing: -0.2,
                              fontWeight: FontWeight.w500,
                              height: 1.55,
                            )
                          : const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                            ),
                    ),
              ),
            ],
          ),
      ], 8),
    );
  }
}

/// Kotak keterangan abu-abu, atau oranye untuk hal yang belum terkirim.
class NoteBox extends StatelessWidget {
  final Widget child;
  final bool warning;

  const NoteBox({super.key, required this.child, this.warning = false});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: warning ? AppColors.warningTint : AppColors.background,
        borderRadius: BorderRadius.circular(12),
      ),
      child: DefaultTextStyle.merge(
        style: TextStyle(
          fontSize: 15,
          height: 1.4,
          color: warning ? AppColors.warningText : AppColors.text,
        ),
        child: child,
      ),
    );
  }
}

/// Baris bawah lembar hasil: angka di kotak kecil + keterangannya.
class CountRow extends StatelessWidget {
  final String count;
  final String label;
  final bool warning;
  final Widget? trailing;

  const CountRow({
    super.key,
    required this.count,
    required this.label,
    this.warning = false,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.only(top: 12),
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: AppColors.divider)),
      ),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: warning ? AppColors.warningTint : AppColors.actionTint,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              count,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: warning ? AppColors.warningTextStrong : AppColors.action,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w500,
                color: AppColors.textStrong,
              ),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

class StatusChip extends StatelessWidget {
  final String label;
  final Color background;
  final Color foreground;

  const StatusChip(
    this.label, {
    super.key,
    required this.background,
    required this.foreground,
  });

  const StatusChip.success(this.label, {super.key})
    : background = AppColors.successTint,
      foreground = AppColors.success;

  const StatusChip.warning(this.label, {super.key})
    : background = AppColors.warningTint,
      foreground = AppColors.warningTextStrong;

  const StatusChip.neutral(this.label, {super.key})
    : background = AppColors.background,
      foreground = AppColors.textStrong;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: foreground,
        ),
      ),
    );
  }
}

/// Judul kecil berhuruf kapital di atas daftar atau bagian.
class SectionLabel extends StatelessWidget {
  final String text;
  const SectionLabel(this.text, {super.key});

  @override
  Widget build(BuildContext context) {
    return Text(
      text.toUpperCase(),
      style: const TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w700,
        color: AppColors.textSecondary,
        letterSpacing: 0.4,
      ),
    );
  }
}

/// Keadaan kosong atau gagal memuat, dengan tombol coba lagi.
class StateMessage extends StatelessWidget {
  final IconData icon;
  final String title;
  final String text;
  final VoidCallback? onRetry;

  const StateMessage({
    super.key,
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
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 72,
              height: 72,
              decoration: const BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 34, color: AppColors.textSecondary),
            ),
            const SizedBox(height: 16),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            Text(
              text,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 15,
                height: 1.4,
                color: AppColors.textSecondary,
              ),
            ),
            if (onRetry != null) ...[
              const SizedBox(height: 20),
              FilledButton.icon(
                onPressed: onRetry,
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Coba lagi'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
