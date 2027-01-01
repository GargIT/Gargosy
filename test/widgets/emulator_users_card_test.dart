import 'dart:io' as io;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gargosy/emulators/emulator_library.dart';
import 'package:gargosy/providers/engine_providers.dart';
import 'package:gargosy/sigil/sigil_save_strategy.dart';
import 'package:gargosy/sigil/sigil_state_store.dart';
import 'package:gargosy/sigil/sigil_sync.dart';
import 'package:gargosy/ui/screens/settings/emulator_users_card.dart';
import 'package:path/path.dart' as p;

import '../helpers/widget_env.dart';

void main() {
  testWidgets('Emulator users (#330): two users wait for a pick; the pick is kept for the profile', (tester) async {
    final tmp = io.Directory.systemTemp.createTempSync('gargosy-users-');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final states = SigilStateStore(p.join(tmp.path, 'sigil'));
    final eden = SigilSaveStrategy.forEmulator(
      'eden',
      base: null,
      emulatorDir: () => tmp.path,
      states: states,
      unitsDir: tmp.path,
      profiles: (_) async => const [SigilProfile('AAAA', 'Ann'), SigilProfile('BBBB', 'Bob')],
    )!;
    await setDesktopSize(tester);
    await tester.pumpWidget(
      testApp(
        const SingleChildScrollView(child: EmulatorUsersCard()),
        overrides: [
          emulatorsProvider.overrideWith(
            (ref) async => const [
              EmulatorInfo(id: 'eden', name: 'Eden', exe: 'eden.exe', supported: true, installedExe: r'C:\G\eden.exe'),
              EmulatorInfo(
                id: 'dolphin',
                name: 'Dolphin',
                exe: 'Dolphin.exe',
                supported: true,
                installedExe: r'C:\D.exe',
              ),
            ],
          ),
          emulatorUsersStrategyProvider.overrideWith((ref, id) => id == 'eden' ? eden : null),
        ],
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Not picked: 2 users'), findsOneWidget);
    expect(find.text('Dolphin'), findsNothing, reason: 'Dolphin keeps no users');

    await tester.tap(find.byKey(const ValueKey('emulator-user-eden')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bob (BBBB)'));
    await tester.pumpAndSettle();
    expect(states.user('eden'), 'BBBB');
    expect(find.text('Bob (BBBB)'), findsOneWidget);
  });
}
