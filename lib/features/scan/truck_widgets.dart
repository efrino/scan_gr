import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/services/truck_session.dart';
import '../../shared/app_colors.dart';
import '../../shared/app_theme.dart';
import '../../shared/format.dart';
import '../../shared/widgets/result_panel.dart';

/// Merapikan nopol selagi diketik; posisi kursor dihitung dari huruf/angka,
/// jadi spasi yang disisipkan tidak menggesernya.
class NopolFormatter extends TextInputFormatter {
  static final _alnum = RegExp('[A-Za-z0-9]');

  @override
  TextEditingValue formatEditUpdate(TextEditingValue old, TextEditingValue v) {
    final text = Nopol.format(v.text);
    final end = v.selection.end.clamp(0, v.text.length);
    var left = _alnum.allMatches(v.text.substring(0, end)).length;
    var cursor = 0;
    while (cursor < text.length && left > 0) {
      if (text[cursor] != ' ') left--;
      cursor++;
    }
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: cursor),
    );
  }
}

/// Wajib diisi sebelum kamera terbuka: satu nopol untuk satu truck.
class NopolForm extends StatefulWidget {
  final ValueChanged<String> onSubmit;

  /// Truck yang baru diselesaikan, null bila baru membuka menu.
  final TruckSession? finished;

  const NopolForm({super.key, required this.onSubmit, this.finished});

  @override
  State<NopolForm> createState() => _NopolFormState();
}

class _NopolFormState extends State<NopolForm> {
  final _controller = TextEditingController();
  bool _showError = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    if (!Nopol.isValid(_controller.text)) {
      setState(() => _showError = true);
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    widget.onSubmit(_controller.text);
  }

  @override
  Widget build(BuildContext context) {
    final finished = widget.finished;
    return ColoredBox(
      color: AppColors.background,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
        children: [
          Text(
            finished == null
                ? 'Masukkan nopol truck'
                : 'Nopol truck berikutnya',
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          Text(
            finished == null
                ? 'Satu nopol untuk satu truck. Kamera terbuka setelah nopol diisi.'
                : 'Truck ${finished.nopol} selesai, ${finished.count} label box discan.',
            style: const TextStyle(
              fontSize: 15,
              height: 1.4,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _controller,
            autofocus: true,
            // visiblePassword: tanpa saran kata, dengan baris angka.
            keyboardType: TextInputType.visiblePassword,
            textCapitalization: TextCapitalization.characters,
            textInputAction: TextInputAction.done,
            inputFormatters: [NopolFormatter()],
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 28,
              fontWeight: FontWeight.w700,
              letterSpacing: 1,
            ),
            decoration: InputDecoration(
              hintText: 'B 1234 XYZ',
              hintStyle: const TextStyle(
                color: Color(0xFF98A2B3),
                fontWeight: FontWeight.w500,
              ),
              contentPadding: const EdgeInsets.symmetric(vertical: 14),
              errorText: _showError
                  ? 'Nopol belum lengkap. Contoh: B 1234 XYZ'
                  : null,
              errorStyle: const TextStyle(fontSize: 14),
            ),
            onChanged: (_) {
              if (_showError) setState(() => _showError = false);
            },
            // Bukan onSubmitted: itu menutup keyboard walau nopol belum lengkap.
            onEditingComplete: _submit,
          ),
          const SizedBox(height: 16),
          FilledButton(onPressed: _submit, child: const Text('Mulai scan')),
        ],
      ),
    );
  }
}

/// Nopol yang sedang discan, selalu terlihat di atas kamera.
class TruckBar extends StatelessWidget {
  final TruckSession truck;

  /// Null selama menunggu server.
  final VoidCallback? onFinish;

  const TruckBar({super.key, required this.truck, required this.onFinish});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
        child: Row(
          children: [
            const Icon(
              Icons.local_shipping_outlined,
              color: AppColors.action,
              size: 28,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    truck.nopol,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 20,
                      height: 1.2,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    '${truck.count} label box · mulai ${formatWhen(truck.startedAt)}',
                    style: const TextStyle(
                      fontSize: 13,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            OutlinedButton(
              onPressed: onFinish,
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, 44),
                padding: const EdgeInsets.symmetric(horizontal: 16),
                foregroundColor: AppColors.action,
                side: const BorderSide(
                  color: AppColors.actionBorder,
                  width: 1.5,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                textStyle: const TextStyle(
                  fontFamily: appFont,
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
              child: const Text('Selesai'),
            ),
          ],
        ),
      ),
    );
  }
}

/// True bila operator memastikan truck ini sudah discan semua.
Future<bool?> showFinishTruck(
  BuildContext context,
  TruckSession truck, {
  required int unsent,
}) {
  return showDialog<bool>(
    context: context,
    builder: (context) => _TruckDialog(
      title: 'Truck ini sudah selesai?',
      nopol: truck.nopol,
      text:
          '${truck.count == 0 ? 'Belum ada label box yang discan' : '${truck.count} label box sudah discan'} '
          'dari truck ini. Nopol akan dihapus, dan truck berikutnya harus diisi nopol baru.',
      note: unsent == 0
          ? null
          : '$unsent scan belum terkirim tetap tersimpan di HP dan dikirim dengan nopol ini.',
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Ya, selesai'),
        ),
        OutlinedButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Belum, lanjut scan'),
        ),
      ],
    ),
  );
}

/// Pengingat berkala. True = masih truck yang sama, false = sudah ganti truck.
Future<bool?> showTruckReminder(
  BuildContext context,
  TruckSession truck, {
  required DateTime now,
}) {
  final minutes = now.difference(truck.confirmedAt).inMinutes;
  final ago = minutes < 60
      ? '$minutes menit'
      : '${minutes ~/ 60} jam${minutes % 60 == 0 ? '' : ' ${minutes % 60} menit'}';
  return showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (context) => PopScope(
      canPop: false,
      child: _TruckDialog(
        title: 'Masih di truck ini?',
        nopol: truck.nopol,
        text:
            'Sudah $ago sejak nopol ini terakhir dipastikan. '
            'Scan berhenti sampai Anda menjawab.',
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Ya, masih truck ini'),
          ),
          OutlinedButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Sudah ganti truck'),
          ),
        ],
      ),
    ),
  );
}

class _TruckDialog extends StatelessWidget {
  final String title;
  final String nopol;
  final String text;
  final String? note;
  final List<Widget> actions;

  const _TruckDialog({
    required this.title,
    required this.nopol,
    required this.text,
    required this.actions,
    this.note,
  });

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.white,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              title,
              style: const TextStyle(
                fontSize: 22,
                height: 1.25,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
              decoration: BoxDecoration(
                color: AppColors.actionTint,
                borderRadius: BorderRadius.circular(12),
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  nopol,
                  style: const TextStyle(
                    fontSize: 30,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1,
                    color: AppColors.action,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              text,
              style: const TextStyle(
                fontSize: 15,
                height: 1.45,
                color: AppColors.textSecondary,
              ),
            ),
            if (note != null) ...[
              const SizedBox(height: 14),
              NoteBox(
                warning: true,
                child: Text(note!, style: const TextStyle(fontSize: 14)),
              ),
            ],
            const SizedBox(height: 20),
            ...spaced(actions, 10),
          ],
        ),
      ),
    );
  }
}
