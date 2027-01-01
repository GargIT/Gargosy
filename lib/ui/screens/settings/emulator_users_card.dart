import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../emulators/emulator_library.dart';
import '../../../l10n/tr.dart';
import '../../../play/play_controller.dart';
import '../../../providers/engine_providers.dart';
import '../../../sigil/sigil_sync.dart';
import '../../widgets/controller_dialogs.dart';
import '../../widgets/toast.dart';
import 'settings_rows.dart';

/// Settings → Emulator settings → Emulator users (#330): for each installed
/// emulator that keeps saves per user of its own (Eden, Ryujinx, Cemu,
/// RPCS3, Xenia), which of its users is this profile's. With one user
/// there's nothing to pick; with several, saves wait until one is picked.
class EmulatorUsersCard extends ConsumerWidget {
  const EmulatorUsersCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rows = [
      for (final e in ref.watch(emulatorsProvider).value ?? const <EmulatorInfo>[])
        if (e.supported && e.installedExe != null && ref.watch(emulatorUsersStrategyProvider(e.id)) != null)
          _UserRow(emulatorId: e.id, name: e.name),
    ];
    if (rows.isEmpty) return const SizedBox.shrink();
    return SettingsCard(
      title: tr('Emulator users'),
      icon: Icons.person_search,
      note: tr(
        'These emulators keep saves per user of their own. With one user, its saves sync. With more, pick the one that is yours, so the right saves go to RomM.',
      ),
      children: rows,
    );
  }
}

class _UserRow extends ConsumerWidget {
  const _UserRow({required this.emulatorId, required this.name});
  final String emulatorId;
  final String name;

  Future<void> _pick(BuildContext context, WidgetRef ref, List<SigilProfile> users) async {
    if (ref.read(playControllerProvider).runningGameId != null) {
      showToast(context, tr('A game is running. Close it first.'), error: true);
      return;
    }
    final strategy = ref.read(emulatorUsersStrategyProvider(emulatorId));
    if (strategy == null) return;
    if (users.isEmpty) {
      showToast(context, tr('{0} has no users yet. Start it once, then pick one here.', [name]));
      return;
    }
    final chosen = strategy.chosenUser;
    final i = await showChoice(
      context,
      title: tr('Your user in {0}', [name]),
      labels: [tr('The only one there'), for (final u in users) _label(u)],
      current: chosen == null ? 0 : users.indexWhere((u) => u.id.toUpperCase() == chosen.toUpperCase()) + 1,
    );
    if (i == null || i < 0) return;
    strategy.chooseUser(i == 0 ? null : users[i - 1].id);
    ref.invalidate(emulatorUsersProvider(emulatorId));
  }

  static String _label(SigilProfile u) => u.name.isEmpty ? u.id : '${u.name} (${u.id})';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final users = ref.watch(emulatorUsersProvider(emulatorId)).value ?? const <SigilProfile>[];
    final chosen = ref.watch(emulatorUsersStrategyProvider(emulatorId))?.chosenUser;
    final picked = chosen == null ? null : users.where((u) => u.id.toUpperCase() == chosen.toUpperCase()).firstOrNull;
    final value = chosen != null
        ? (picked == null ? chosen : _label(picked))
        : users.length > 1
        ? tr('Not picked: {0} users', [users.length])
        : users.length == 1
        ? _label(users.single)
        : tr('No users yet');
    return SettingsField(
      key: ValueKey('emulator-user-$emulatorId'),
      label: name,
      value: value,
      icon: chosen == null && users.length > 1 ? Icons.warning_amber : null,
      actionIcon: Icons.expand_more,
      onActivate: () => _pick(context, ref, users),
    );
  }
}
