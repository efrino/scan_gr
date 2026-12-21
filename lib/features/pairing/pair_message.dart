import '../../core/services/tag_fifo_service.dart';

/// Penjelasan penolakan untuk operator: apa yang terjadi dan harus apa.
class PairMessage {
  final String title;
  final String action;

  const PairMessage(this.title, this.action);

  factory PairMessage.of(TagFifoResult r) => switch (r.code) {
    'MISMATCH' => const PairMessage(
      'TAG FIFO tidak cocok',
      'TAG ini milik label box lain. Cari TAG FIFO yang benar, lalu scan lagi.',
    ),
    'ALREADY_PAIRED' => PairMessage(
      'Sudah dikawinkan',
      r.text('paired_at').isEmpty
          ? r.message
          : 'Oleh ${r.text('paired_name').isEmpty ? '-' : r.text('paired_name')}, '
                '${formatDateTime(r.text('paired_at'))}. Lanjut ke label box berikutnya.',
    ),
    'NOT_SCANNED' => const PairMessage(
      'Belum scan kedatangan',
      'Scan label box ini di menu Scan Kedatangan dulu, baru dikawinkan.',
    ),
    'NOT_PRINTED' => const PairMessage(
      'TAG FIFO belum dicetak',
      'Cetak TAG FIFO label box ini dulu dari portal MSPIN.',
    ),
    'NOT_MATERIAL' => const PairMessage(
      'Tidak perlu TAG FIFO',
      'Part ini bertipe CKD, jadi tidak perlu dikawinkan.',
    ),
    'NOT_IN_MASTER' => PairMessage(
      'Part belum terdaftar',
      'Part ${r.text('material')} belum ada di master TAG FIFO. Hubungi IT.',
    ),
    'NOT_FOUND' => const PairMessage(
      'Label box tidak ditemukan',
      'Pastikan yang discan adalah barcode di label box.',
    ),
    'CANCELED' => const PairMessage(
      'Label box dibatalkan',
      'Label box ini sudah dibatalkan dan tidak boleh dipakai.',
    ),
    'NOT_TAG' => const PairMessage(
      'Bukan TAG FIFO',
      'Scan QR di TAG FIFO. TAG cetakan lama harus dicetak ulang dari portal MSPIN.',
    ),
    'LABEL_IS_TAG' => const PairMessage(
      'Ini TAG FIFO',
      'Scan label box-nya dulu, baru TAG FIFO.',
    ),
    'NO_NIK' => const PairMessage(
      'Akun belum punya NIK',
      'Hubungi admin untuk mengisi NIK akun Anda.',
    ),
    TagFifoResult.unavailable => const PairMessage(
      'Fitur belum aktif',
      'Pengawinan TAG FIFO belum aktif di server. Hubungi IT.',
    ),
    TagFifoResult.network => const PairMessage(
      'Tidak ada koneksi',
      'Periksa jaringan, lalu tekan Coba lagi. Pengawinan tidak disimpan di HP, jadi harus terkirim sekarang.',
    ),
    TagFifoResult.serverError => const PairMessage(
      'Server bermasalah',
      'Data belum tercatat. Tekan Coba lagi, atau hubungi IT.',
    ),
    _ => PairMessage('Tidak bisa diproses', r.message),
  };

  /// `2026-12-17 15:20:00` → `17-12-2026 15:20`.
  static String formatDateTime(String raw) {
    final d = DateTime.tryParse(raw);
    if (d == null) return raw;
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(d.day)}-${two(d.month)}-${d.year} ${two(d.hour)}:${two(d.minute)}';
  }
}
