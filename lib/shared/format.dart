const _days = ['Senin', 'Selasa', 'Rabu', 'Kamis', 'Jumat', 'Sabtu', 'Minggu'];
const _months = [
  'Januari',
  'Februari',
  'Maret',
  'April',
  'Mei',
  'Juni',
  'Juli',
  'Agustus',
  'September',
  'Oktober',
  'November',
  'Desember',
];

String two(int n) => n.toString().padLeft(2, '0');

DateTime? parseDate(dynamic raw) =>
    raw == null ? null : DateTime.tryParse(raw.toString());

/// `08:15`
String formatHm(DateTime d) => '${two(d.hour)}:${two(d.minute)}';

/// `21-12-2026`
String formatDmy(DateTime d) => '${two(d.day)}-${two(d.month)}-${d.year}';

/// `21-12-2026 08:15`
String formatDmyHm(DateTime d) => '${formatDmy(d)} ${formatHm(d)}';

/// `Senin, 21 Desember 2026`
String formatLongDate(DateTime d) =>
    '${_days[d.weekday - 1]}, ${d.day} ${_months[d.month - 1]} ${d.year}';

/// `21 Des 2026`
String formatShortDate(DateTime d) =>
    '${d.day} ${_months[d.month - 1].substring(0, 3)} ${d.year}';

String weekdayName(DateTime d) => _days[d.weekday - 1];

bool isSameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

/// Jam saja bila hari ini, selain itu dengan tanggal.
String formatWhen(DateTime d, {DateTime? now}) =>
    isSameDay(d, now ?? DateTime.now()) ? formatHm(d) : formatDmyHm(d);

/// `100.0` → `100`, `null` → `-`.
String formatQty(dynamic raw) {
  final n = raw is num ? raw : num.tryParse('${raw ?? ''}');
  if (n == null) return '-';
  return n == n.roundToDouble() ? '${n.toInt()}' : '$n';
}

/// Huruf depan dua kata pertama: `Operator Contoh` → `OC`.
String initials(String name) {
  final words = name.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
  final letters = words.take(2).map((w) => w[0].toUpperCase()).join();
  return letters.isEmpty ? '?' : letters;
}
