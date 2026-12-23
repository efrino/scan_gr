/// Mengabaikan barang yang baru diproses selama masih di depan kamera, supaya
/// dialog yang sama tidak muncul lagi begitu ditutup.
class PairGuard {
  PairGuard({this.gap = const Duration(milliseconds: 1200)});

  final Duration gap;

  /// Kapan tiap kode yang sudah diproses terakhir terlihat kamera.
  final _seen = <String, DateTime>{};

  /// Tandai [code] sudah diproses.
  void remember(String code, DateTime now) => _seen[code.trim()] = now;

  /// Operator minta ulang: [code] boleh diproses lagi walau masih di kamera.
  void forget(String code) => _seen.remove(code.trim());

  /// True bila [code] belum pernah diproses, atau sudah hilang dari kamera
  /// selama [gap] lalu diarahkan lagi.
  bool isNew(String code, DateTime now) {
    final value = code.trim();
    final lastSeen = _seen[value];
    if (lastSeen == null) return true;
    _seen[value] = now;
    return now.difference(lastSeen) >= gap;
  }
}
