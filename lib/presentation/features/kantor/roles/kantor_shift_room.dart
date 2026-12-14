import 'package:flutter/material.dart';

import '../../../design_system/design_system.dart';
import 'kantor_role.dart';
import 'kantor_ui.dart';

/// Ruangan pilihan di lembar "Mulai shift" (web `#sh-room`).
typedef KantorShiftRoom = ({String room, bool keep});

/// Isi body `POST …/start`: ruangan lain hanya untuk shift ini, kecuali
/// [KantorShiftRoom.keep] (role dipindah lewat PATCH dulu, lihat [kantorApplyShiftRoom]).
Map<String, dynamic> kantorShiftRoomBody(KantorShiftRoom? sel, String home) =>
    sel != null && sel.room.isNotEmpty && sel.room != home && !sel.keep
    ? {'room': sel.room}
    : const {};

/// Pindahkan role secara permanen kalau pemilik mencentang "jadikan tetap".
Future<void> kantorApplyShiftRoom(
  KantorShiftRoom? sel,
  String home,
  Future<dynamic> Function(String path, Object body) patch,
  String rolePath,
) async {
  if (sel == null || !sel.keep || sel.room.isEmpty || sel.room == home) return;
  await patch(rolePath, {'room': sel.room});
}

/// Pilih ruangan untuk shift ini; bawaannya ruangan asal role.
class KantorShiftRoomField extends StatefulWidget {
  const KantorShiftRoomField({
    super.key,
    required this.rooms,
    required this.home,
    required this.onChanged,
  });

  final List<KantorRoom> rooms;
  final String home;
  final ValueChanged<KantorShiftRoom> onChanged;

  @override
  State<KantorShiftRoomField> createState() => _KantorShiftRoomFieldState();
}

class _KantorShiftRoomFieldState extends State<KantorShiftRoomField> {
  late String _room = widget.home;
  bool _keep = false;

  void _emit() => widget.onChanged((room: _room, keep: _keep));

  @override
  Widget build(BuildContext context) {
    final g = context.ghina;
    final rooms = [
      for (final r in widget.rooms)
        if (r.hasDesk) r,
    ];
    if (rooms.isEmpty) return const SizedBox.shrink();
    final moved = _room != widget.home;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        KantorPickField<String>(
          label: 'Ruangan',
          value: _room,
          options: [
            for (final r in rooms)
              KantorChoice(
                r.id,
                r.id == widget.home ? '${r.name} (ruangan role)' : r.name,
                r.path,
              ),
          ],
          onChanged: (v) {
            setState(() => _room = v);
            _emit();
          },
        ),
        if (moved) ...[
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            dense: true,
            title: const Text('Jadikan ruangan tetap role ini'),
            value: _keep,
            onChanged: (v) {
              setState(() => _keep = v ?? false);
              _emit();
            },
          ),
          if (!_keep)
            Text(
              'Hanya untuk shift ini: agen bekerja di folder dan Mac ruangan ini, role tetap di ruangan asalnya.',
              style: GhinaType.bodyS.copyWith(color: g.textSecondary),
            ),
        ],
      ],
    );
  }
}
