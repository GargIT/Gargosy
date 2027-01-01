import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gargosy/core/input/gamepad_service.dart';
import 'package:gargosy/core/romm/romm_models.dart';
import 'package:gargosy/core/romm/romm_service.dart';
import 'package:gargosy/core/romm/save_history.dart';
import 'package:gargosy/core/save/catalog/save_catalog.dart';
import 'package:gargosy/core/save/catalog/save_entry.dart';
import 'package:gargosy/core/save/catalog/save_maker.dart';
import 'package:gargosy/library/upload_queue.dart';
import 'package:gargosy/play/play_engine.dart';
import 'package:gargosy/play/play_menu.dart';
import 'package:gargosy/providers/library_providers.dart';
import 'package:gargosy/providers/romm_providers.dart';
import 'package:gargosy/ui/screens/game/save_history_screen.dart';
import 'package:gargosy/ui/screens/game/save_versions_screen.dart';
import 'package:gargosy/ui/screens/game/saves_tab.dart';

import '../helpers/fake_dio_adapter.dart';
import '../helpers/game_fixtures.dart';
import '../helpers/widget_env.dart';
import '../unit/play_controller_test.dart' show FakeEngine;
import '../unit/save_history_test.dart' show channelJson, snapshotJson;

const _mgba = SaveMaker('retroarch', coreId: 'mgba');

void main() {
  final g = Game.fromJson(gameJson(7, 'G', fsName: 'G.gba'));
  final own = RommChannel.fromJson(channelJson())!;
  final theirs = RommChannel.fromJson(channelJson(own: false, label: 'Her run'))!;

  FakeEngine engine() => FakeEngine()
    ..menu = PlayMenu(
      emulators: const [EmulatorOption(_mgba, 'RetroArch')],
      platformDefault: _mgba,
      catalog: SaveCatalog(
        thisPc: const [],
        backups: const [],
        romm: [
          RommSaveGroup(
            slot: 'autosave',
            tag: 'retroarch-mgba',
            newest: SaveEntry(
              source: SaveSource.romm,
              fileName: 'held.srm',
              savedAt: DateTime(2026, 12, 20),
              maker: _mgba,
              tag: 'retroarch-mgba',
              slot: 'autosave',
              rommSave: const {'id': 52},
            ),
            older: const [],
          ),
        ],
        rommOffline: false,
      ),
    );

  RommService romm(FakeDioAdapter a) => RommService(
    RomMConfig(baseUrl: 'https://romm.example', username: '', password: '', apiKey: 't'),
    dio: fakeDio(a),
    skipConnectivityCheck: true,
  );

  /// Lets the fake RomM answer: its replies come through real futures.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();
  }

  Future<void> focus(WidgetTester tester, String text) async {
    Focus.of(tester.element(find.text(text).first)).requestFocus();
    await tester.pumpAndSettle();
  }

  testWidgets("the Saves tab: a save the history holds is tagged, and Delete says why without asking RomM", (
    tester,
  ) async {
    await setDesktopSize(tester);
    final e = engine();
    await tester.pumpWidget(
      testApp(
        SavesTab(game: g),
        overrides: [
          playEngineProvider.overrideWithValue(e),
          uploadsWaitingProvider.overrideWith((ref, id) => const []),
          saveHistoryProvider.overrideWith((ref, id) async => SaveHistory(channels: [own], heldSaveIds: const {52})),
        ],
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('save history'), findsOneWidget);
    expect(find.text('Save history'), findsOneWidget);
    await focus(tester, 'held.srm');
    await press(tester, GameAction.confirmHold);
    expect(find.text('Delete this save from RomM?'), findsNothing);
    expect(find.textContaining("can't be deleted on its own"), findsOneWidget);
    expect(e.steps, isEmpty);
  });

  testWidgets("the Saves tab shows no Save history before RomM 5.5", (tester) async {
    await setDesktopSize(tester);
    await tester.pumpWidget(
      testApp(
        SavesTab(game: g),
        overrides: [
          playEngineProvider.overrideWithValue(engine()),
          uploadsWaitingProvider.overrideWith((ref, id) => const []),
          saveHistoryProvider.overrideWith((ref, id) async => null),
        ],
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Save history'), findsNothing);
    expect(find.text('save history'), findsNothing);
  });

  testWidgets("the history lists the player's own channels; X deletes one after asking", (tester) async {
    await setDesktopSize(tester);
    final a = FakeDioAdapter((r) => (status: 204, body: null));
    await tester.pumpWidget(
      testApp(
        SaveHistoryScreen(game: g),
        overrides: [
          rommOfflineProvider.overrideWithValue(false),
          rommServiceProvider.overrideWithValue(romm(a)),
          playEngineProvider.overrideWithValue(engine()),
          saveHistoryProvider.overrideWith(
            (ref, id) async => SaveHistory(channels: [own, theirs], heldSaveIds: const {}),
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('autosave'), findsOneWidget);
    expect(find.text('Her run'), findsNothing);
    expect(find.textContaining('12 versions'), findsOneWidget);
    await press(tester, GameAction.detail);
    expect(find.text('Delete this save history?'), findsOneWidget);
    await tester.tap(find.text('Delete'));
    await settle(tester);
    expect(a.requests.map((r) => '${r.method} ${r.path}'), ['DELETE /api/channels/${own.id}']);
    expect(find.text('Deleted on RomM.'), findsOneWidget);
  });

  group('versions', () {
    late FakeDioAdapter a;
    late FakeEngine e;

    Future<void> pump(WidgetTester tester) async {
      await setDesktopSize(tester);
      e = engine();
      a = FakeDioAdapter((r) {
        if (r.method == 'GET' && r.path == '/api/snapshots') {
          return (status: 200, body: [snapshotJson(12), snapshotJson(11)]);
        }
        if (r.method == 'PATCH') return (status: 200, body: snapshotJson(12, pinned: true));
        return (status: 200, body: snapshotJson(11));
      });
      await tester.pumpWidget(
        testApp(
          SaveVersionsScreen(game: g, channel: own),
          overrides: [
            rommOfflineProvider.overrideWithValue(false),
            rommServiceProvider.overrideWithValue(romm(a)),
            playEngineProvider.overrideWithValue(e),
          ],
        ),
      );
      await settle(tester);
    }

    testWidgets('lists them newest first, the newest tagged; Y pins one', (tester) async {
      await pump(tester);
      expect(find.text('newest'), findsOneWidget);
      expect(find.textContaining('from Steam Deck (Argosy)'), findsNWidgets(2));
      expect(find.text('pinned'), findsNothing);
      await press(tester, GameAction.favorite);
      await settle(tester);
      expect(a.requests.last.method, 'PATCH');
      expect(a.requests.last.path, '/api/snapshots/12');
      expect(a.requests.last.data, {'is_pinned': true});
      expect(find.text('pinned'), findsOneWidget);
    });

    testWidgets('A puts an older version on this PC after asking, then RomM is told this device holds it', (
      tester,
    ) async {
      await pump(tester);
      await focus(tester, 'newest');
      await press(tester, GameAction.down);
      await press(tester, GameAction.confirm);
      await tester.tap(find.text('Put on this PC'));
      await tester.pumpAndSettle();
      expect(find.text('Put this version on this PC?'), findsOneWidget);
      await tester.tap(find.text('Put it on this PC'));
      await settle(tester);
      expect(e.steps, ['restore']);
      final hold = a.requests.last;
      expect(hold.path, '/api/snapshots/11');
      expect(hold.queryParameters['hold'], true);
      expect(find.textContaining('on this PC now'), findsOneWidget);
    });
  });
}
