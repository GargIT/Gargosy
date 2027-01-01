import 'dart:io' as io;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gargosy/core/romm/romm_models.dart';
import 'package:gargosy/core/save/formats/ps1_memory_card.dart';
import 'package:gargosy/core/save/formats/ps2_memory_card.dart';
import 'package:gargosy/core/save/local_save_deletion.dart';
import 'package:gargosy/core/save/save_state_info.dart';
import 'package:gargosy/core/save/save_strategy.dart';
import 'package:gargosy/core/save/state_sync_capable.dart';
import 'package:gargosy/core/save/strategies/dolphin_save_strategy.dart';
import 'package:gargosy/core/save/strategies/mgba_save_strategy.dart';
import 'package:gargosy/core/save/strategies/ppsspp_save_strategy.dart';
import 'package:gargosy/core/storage/directory_service.dart';
import 'package:gargosy/emulators/pcsx2_folder_card.dart';
import 'package:gargosy/sigil/old_units.dart';
import 'package:gargosy/sigil/sigil_engine.dart';
import 'package:gargosy/sigil/sigil_save_strategy.dart';
import 'package:gargosy/sigil/sigil_state_store.dart';
import 'package:gargosy/sigil/sigil_sync.dart';
import 'package:path/path.dart' as p;

import '../helpers/game_fixtures.dart';
import '../helpers/profile_test_env.dart';
import '../helpers/ps1_card_builder.dart';

/// PPSSPP's app-support folder is [dir] (its PSP folder inside).
class _FixedDirs extends DirectoryService {
  _FixedDirs(this.dir) : super(MemoryPrefs());
  final String dir;
  @override
  Future<String> getEmulatorAppSupportDirectory(String emulatorId, {String? platformSlug}) async => dir;
  @override
  Future<String?> findEmulatorExecutable(String emulatorId, String executableName) async => null;
}

/// The emulator's old strategy: records what reaches it.
class _Base extends SaveStrategy {
  final calls = <String>[];
  @override
  String get strategyId => 'mgba';
  @override
  Future<String?> getSaveDir(Game game, String romPath) async => r'C:\base';
  @override
  Future<List<io.File>> getSaveFiles(
    Game game,
    String romPath, {
    DateTime? sessionStart,
    String syncMode = 'both',
  }) async {
    calls.add('getSaveFiles ${game.platformSlug}');
    return [];
  }

  @override
  Future<bool> restoreSave(Game game, String destPath, Uint8List data, String filename) async {
    calls.add('restoreSave ${game.platformSlug}');
    return true;
  }
}

class _StateBase extends _Base with StateSyncCapable {
  @override
  String get strategyId => 'pcsx2';
  @override
  Future<String> stateDirectory(Game game, String romPath) async => r'C:\states';
  @override
  Future<bool Function(String fileName)?> stateFileMatcher(Game game, String romPath) async =>
      (n) => n == 'x.p2s';
}

Game _game(String slug, {String? titleId, String? saveTarget}) => Game.fromJson({
  ...gameJson(42, 'Tetris', fsName: 'Tetris (World).gb'),
  'platform_slug': slug,
  'title_id': ?titleId,
  'save_target': ?saveTarget,
});

void main() {
  late io.Directory tmp;
  late String emulatorDir;
  late SigilStateStore states;
  late _Base base;
  setUp(() {
    tmp = io.Directory.systemTemp.createTempSync('gargosy-sigilstrategy-');
    emulatorDir = p.join(tmp.path, 'emulators', 'mgba');
    states = SigilStateStore(p.join(tmp.path, 'sigil'));
    base = _Base();
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  SigilSaveStrategy mgba({SaveStrategy? b}) => SigilSaveStrategy.forEmulator(
    'mgba',
    base: b ?? base,
    emulatorDir: () => emulatorDir,
    states: states,
    unitsDir: p.join(tmp.path, 'sigil', 'units'),
  )!;

  final rom = r'D:\roms\gb\Tetris (World).gb';

  void putSave(List<int> bytes) => io.File(p.join(emulatorDir, 'saves', 'Tetris (World).sav'))
    ..createSync(recursive: true)
    ..writeAsBytesSync(bytes);

  test("a Game Boy game's save comes as sigil's unit file, for the autosave slot", () async {
    putSave(List.filled(32768, 5));
    final s = mgba();
    final files = await s.getSaveFiles(_game('gb'), rom);
    expect(files.map((f) => p.basename(f.path)), ['Tetris (World).srm']);
    expect(files.single.readAsBytesSync(), List.filled(32768, 5));
    expect(s.uploadSlotFor(_game('gb')), 'autosave');
    expect(s.restoresUnitsItselfFor(_game('gb')), isTrue);
    expect(base.calls, isEmpty);
  });

  test("the unit file has the save's own time, not the time it was made (the play screen compares by it)", () async {
    putSave(List.filled(32768, 5));
    final when = DateTime(2024, 3, 5, 10, 30);
    io.File(p.join(emulatorDir, 'saves', 'Tetris (World).sav')).setLastModifiedSync(when);
    final unit = (await mgba().getSaveFiles(_game('gb'), rom)).single;
    expect(unit.lastModifiedSync(), when);
  });

  test("PCSX2: the game's own save folder gives the time, not another card sigil also read", () async {
    final dir = p.join(tmp.path, 'pcsx2');
    final card = p.join(dir, 'PCSX2', 'memcards', 'Mcd001.ps2');
    ensurePcsx2FolderCard(card);
    final save = io.File(p.join(card, 'BASLUS-20328SAVE', 'SAVE.DAT'))
      ..createSync(recursive: true)
      ..writeAsBytesSync(List.filled(4000, 6));
    final saved = DateTime(2024, 3, 5, 10, 30);
    save.setLastModifiedSync(saved);
    // Card 2, an 8 MB file card sigil also reads, written later by another game.
    io.File(p.join(dir, 'PCSX2', 'memcards', 'Mcd002.ps2'))
      ..writeAsBytesSync(Ps2MemoryCard.formatted())
      ..setLastModifiedSync(DateTime(2025, 1, 1));
    final game = Game.fromJson({
      ...gameJson(8, 'Game A', fsName: 'Game A (USA).chd'),
      'platform_slug': 'ps2',
      'title_id': 'SLUS-20328',
      'save_target': 'BASLUS-20328',
      'save_target_layout': 'folder-prefix',
    });
    final s = SigilSaveStrategy.forEmulator(
      'pcsx2',
      base: null,
      emulatorDir: () => dir,
      states: states,
      unitsDir: p.join(tmp.path, 'u'),
    )!;
    final unit = (await s.getSaveFiles(game, r'D:\roms\Game A (USA).chd')).single;
    expect(unit.lastModifiedSync(), saved);
  });

  test('the sync state is stored only after the upload, never at collect', () async {
    putSave(List.filled(32768, 5));
    final s = mgba();
    final game = _game('gb');
    await s.getSaveFiles(game, rom);
    expect(states.read('mgba', game.id), isNull);
    await s.afterUpload(game, rom);
    expect(states.read('mgba', game.id), isNotNull);
  });

  group("this PC's newer save is protected", () {
    late List<bool> overwrites;
    late List<String?> names;
    SigilSaveStrategy watching({int failWith = 0}) => SigilSaveStrategy.forEmulator(
      'mgba',
      base: base,
      emulatorDir: () => emulatorDir,
      states: states,
      unitsDir: p.join(tmp.path, 'u'),
      restore: (call, unit) async {
        overwrites.add(call.overwriteLocal);
        names.add(call.unitName);
        if (failWith != 0) throw SigilSyncError(failWith, 'conflict');
        return const SigilRestored(state: null, hardcoreMarker: false);
      },
    )!;
    setUp(() {
      overwrites = [];
      names = [];
    });

    test("restore tells sigil the name RomM stored the unit under (sigil 2 places a save by it, #330)", () async {
      await watching().restoreSave(_game('gb'), rom, Uint8List(10), 'Tetris (World).srm');
      expect(names, ['Tetris (World).srm']);
    });

    test("an automatic pull never overwrites a local change; a restore you chose does", () async {
      final s = watching();
      await s.restoreSave(_game('gb'), rom, Uint8List(10), 'x.srm');
      await SaveStrategy.chosenRestore(() => s.restoreSave(_game('gb'), rom, Uint8List(10), 'x.srm'));
      expect(overwrites, [false, true]);
    });

    test('a local change met by an automatic pull keeps the local save and says why', () async {
      await expectLater(
        watching(failWith: -9).restoreSave(_game('gb'), rom, Uint8List(10), 'x.srm'),
        throwsA(isA<SaveSyncNotPossibleException>().having((e) => e.message, 'message', contains('this PC'))),
      );
    });

    test(
      "the engine's newer-local guard stays on: the pull needn't finish first unless the old strategy says so",
      () async {
        expect(await watching().pullMustFinishBeforeLaunch(_game('gb'), rom), isFalse);
      },
    );
  });

  test('a unit from RomM is restored through sigil into the save root', () async {
    final s = mgba();
    expect(
      await s.restoreSave(_game('gb'), rom, Uint8List.fromList(List.filled(32768, 8)), 'Tetris (World).srm'),
      isTrue,
    );
    expect(io.File(p.join(emulatorDir, 'saves', 'Tetris (World).sav')).readAsBytesSync(), List.filled(32768, 8));
  });

  test("a backup (a zip of the unit) goes back through sigil, not unzipped into a folder", () async {
    final zip = Archive()..addFile(ArchiveFile.bytes('Tetris (World).srm', List.filled(32768, 3)));
    final s = mgba();
    expect(await s.restoreBackup(_game('gb'), rom, Uint8List.fromList(ZipEncoder().encodeBytes(zip)), 'b.zip'), isTrue);
    expect(io.File(p.join(emulatorDir, 'saves', 'Tetris (World).sav')).readAsBytesSync(), List.filled(32768, 3));
  });

  test("a platform sigil doesn't sync for this emulator (SNES in mGBA) stays with the old strategy", () async {
    final s = mgba();
    await s.getSaveFiles(_game('snes'), r'D:\roms\snes\Game.sfc');
    await s.restoreSave(_game('snes'), r'D:\roms\snes\Game.sfc', Uint8List(10), 'Game.srm');
    expect(base.calls, ['getSaveFiles snes', 'restoreSave snes']);
    expect(s.uploadSlotFor(_game('snes')), 'gargosy');
  });

  test(
    "GBA in mGBA (#330): a .sav mGBA's own strategy uploaded comes back as mGBA's .sav, then goes up as sigil's unit",
    () async {
      final s = mgba();
      final gba = _game('gba');
      const gbaRom = r'D:\roms\gba\Tetris (World).gba';
      final chip = Uint8List.fromList([for (var i = 0; i < 65536; i++) (i * 7) & 0xFF]);
      expect(await s.restoreSave(gba, gbaRom, chip, 'Tetris (World).sav'), isTrue);
      expect(io.File(p.join(emulatorDir, 'saves', 'Tetris (World).sav')).readAsBytesSync(), chip);
      final up = await s.getSaveFiles(gba, gbaRom);
      expect(up.map((f) => p.basename(f.path)), ['Tetris (World).srm']);
      expect(up.single.readAsBytesSync(), chip);
      expect(s.uploadSlotFor(gba), 'autosave');
      expect(base.calls, isEmpty);
    },
  );

  test(
    "standalone melonDS (#330): a raw .sav uploaded before sigil comes back in portable\\saves and goes up raw",
    () async {
      final dir = p.join(tmp.path, 'melonds');
      final s = SigilSaveStrategy.forEmulator(
        'melonds',
        base: base,
        emulatorDir: () => dir,
        states: states,
        unitsDir: p.join(tmp.path, 'u'),
      )!;
      final ds = Game.fromJson({...gameJson(9, 'Mario', fsName: 'Mario.nds'), 'platform_slug': 'nds'});
      const dsRom = r'D:\roms\nds\Mario.nds';
      final save = Uint8List.fromList([for (var i = 0; i < 8192; i++) (i * 3) & 0xFF]);
      expect(await s.restoreSave(ds, dsRom, save, 'Mario.sav'), isTrue);
      expect(io.File(p.join(dir, 'portable', 'saves', 'Mario.sav')).readAsBytesSync(), save);
      expect((await s.getSaveFiles(ds, dsRom)).single.readAsBytesSync(), save);
      expect(base.calls, isEmpty);
    },
  );

  group("#94: deleting this PC's save", () {
    test("a Game Boy save is the game's own file: that file, and no other game's", () async {
      putSave(List.filled(32768, 5));
      io.File(p.join(emulatorDir, 'saves', 'Zelda.sav')).writeAsBytesSync(List.filled(32768, 1));
      final plan = await mgba().saveDeletionFor(_game('gb'), rom);
      expect(plan.files.map((f) => p.normalize(f.path)), [
        p.normalize(p.join(emulatorDir, 'saves', 'Tetris (World).sav')),
      ]);
      expect(plan.shared, isEmpty);
    });

    test('no save on this PC: refused with why', () async {
      await expectLater(
        mgba().saveDeletionFor(_game('gb'), rom),
        throwsA(isA<SaveSyncNotPossibleException>().having((e) => e.message, 'message', contains('no save'))),
      );
    });

    test("after the delete sigil's last sync goes, so RomM's save comes back as new", () async {
      putSave(List.filled(32768, 5));
      final s = mgba();
      final game = _game('gb');
      await s.getSaveFiles(game, rom);
      await s.afterUpload(game, rom);
      expect(states.read('mgba', game.id), isNotNull);
      await s.afterSaveDeleted(game, rom);
      expect(states.read('mgba', game.id), isNull);
    });

    final aceCombat = Game.fromJson({
      ...gameJson(8, 'Game A', fsName: 'Game A (USA).chd'),
      'platform_slug': 'ps2',
      'title_id': 'SLUS-20328',
      'save_target': 'BASLUS-20328',
      'save_target_layout': 'folder-prefix',
    });
    SigilSaveStrategy pcsx2(String dir) => SigilSaveStrategy.forEmulator(
      'pcsx2',
      base: null,
      emulatorDir: () => dir,
      states: states,
      unitsDir: p.join(tmp.path, 'u'),
    )!;

    test("PCSX2's folder card: the game's save folders go, another game's stays", () async {
      final dir = p.join(tmp.path, 'pcsx2');
      final card = p.join(dir, 'PCSX2', 'memcards', 'Mcd001.ps2');
      ensurePcsx2FolderCard(card);
      for (final n in ['BASLUS-20328SAVE', 'BASLUS-20328OPT', 'BASLUS-20851DATA']) {
        io.File(p.join(card, n, 'SAVE.DAT'))
          ..createSync(recursive: true)
          ..writeAsBytesSync(List.filled(4000, 6));
      }
      final plan = await pcsx2(dir).saveDeletionFor(aceCombat, 'D:/roms/ps2/Game A (USA).chd');
      expect(plan.folders.map((d) => p.basename(d.path)), unorderedEquals(['BASLUS-20328SAVE', 'BASLUS-20328OPT']));
      expect(plan.files, isEmpty);
      expect(plan.cards, isEmpty);
    });

    test("PCSX2's file card: the card without the game's save, another game's kept", () async {
      final dir = p.join(tmp.path, 'pcsx2');
      final path = p.join(dir, 'PCSX2', 'memcards', 'Mcd001.ps2');
      Ps2CardSave save(String n) => Ps2CardSave(
        name: n,
        files: [Ps2CardFile(name: 'd', data: Uint8List(3000))],
      );
      io.File(path)
        ..createSync(recursive: true)
        ..writeAsBytesSync(
          Ps2MemoryCard.parse(Ps2MemoryCard.formatted())
              .withSaves([save('BASLUS-20328SAVE'), save('BASLUS-20851DATA')], (_) => false),
        );
      final plan = await pcsx2(dir).saveDeletionFor(aceCombat, 'D:/roms/ps2/Game A (USA).chd');
      expect(plan.cards.keys.map(p.normalize), [p.normalize(path)]);
      expect(Ps2MemoryCard.parse(plan.cards.values.single).saves.map((s) => s.name), ['BASLUS-20851DATA']);
    });

    test("DuckStation's shared card: the game's save is marked deleted, another game's kept", () async {
      final dir = p.join(tmp.path, 'duckstation');
      final path = p.join(dir, 'memcards', 'shared_card_1.mcd');
      io.File(path)
        ..createSync(recursive: true)
        ..writeAsBytesSync(
          buildPs1Card([
            (name: 'BASCUS-94163FF7', blocks: [1], fill: 0x33),
            (name: 'BASLUS-00594GAME', blocks: [2], fill: 0x44),
          ]),
        );
      final ff7 = Game.fromJson({
        ...gameJson(11, 'Final Fantasy VII', fsName: 'FF7.chd'),
        'platform_slug': 'psx',
        'title_id': 'SCUS-94163',
      });
      final s = SigilSaveStrategy.forEmulator(
        'duckstation',
        base: null,
        emulatorDir: () => dir,
        states: states,
        unitsDir: p.join(tmp.path, 'u'),
        content: (game, romPath) async => (root: dir, stem: 'FF7', options: const {'Card1Type': 'Shared'}),
      )!;
      final plan = await s.saveDeletionFor(ff7, 'D:/roms/psx/FF7.chd');
      final after = plan.cards.values.single;
      expect(Ps1MemoryCard.parse(after).saves.map((s) => s.name), ['BASLUS-00594GAME']);
      expect(entryState(after, 1), 0xA1, reason: 'deleted, as the PS1 deletes a save');
      expect(entryState(after, 2), 0x51);
      expect(
        blockData(after, 2).sublist(1),
        List.filled(8191, 0x44),
        reason: "the other game's bytes stay where they were",
      );
    });

    test("PSP: the game's SAVEDATA folders go, another game's stays", () async {
      final dir = p.join(tmp.path, 'ppsspp');
      for (final n in ['ULUS10064DATA', 'ULUS10064SYS', 'ULUS99999']) {
        for (final f in ['DATA.BIN', 'PARAM.SFO']) {
          io.File(p.join(dir, 'PSP', 'SAVEDATA', n, f))
            ..createSync(recursive: true)
            ..writeAsBytesSync(List.filled(100, 1));
        }
      }
      final s = SigilSaveStrategy.forEmulator(
        'ppsspp',
        base: null,
        emulatorDir: () => dir,
        states: states,
        unitsDir: p.join(tmp.path, 'u'),
      )!;
      final psp = Game.fromJson({
        ...gameJson(5, 'X', fsName: 'X.iso'),
        'platform_slug': 'psp',
        'title_id': 'ULUS10064',
      });
      final plan = await s.saveDeletionFor(psp, 'D:/roms/psp/X.iso');
      expect(plan.folders.map((d) => p.basename(d.path)), unorderedEquals(['ULUS10064DATA', 'ULUS10064SYS']));
    });

    test("a GameCube card is refused; another platform's save goes to the old strategy", () async {
      final s = SigilSaveStrategy.forEmulator(
        'dolphin',
        base: null,
        emulatorDir: () => p.join(tmp.path, 'dolphin'),
        states: states,
        unitsDir: p.join(tmp.path, 'u'),
      )!;
      await expectLater(
        s.saveDeletionFor(_game('ngc'), 'D:/roms/ngc/Game.rvz'),
        throwsA(isA<SaveSyncNotPossibleException>().having((e) => e.message, 'message', contains('memory card'))),
      );
      await mgba()
          .saveDeletionFor(_game('snes'), 'D:/roms/snes/Game.sfc')
          .catchError((Object _) => const LocalSaveDeletion());
      expect(base.calls, contains('getSaveFiles snes'));
    });
  });

  test("PPSSPP (#59): sigil syncs its saves, its states go through PPSSPP's own strategy", () async {
    final dir = p.join(tmp.path, 'emulators', 'ppsspp');
    io.Directory(p.join(dir, 'PSP')).createSync(recursive: true);
    final s = SigilSaveStrategy.forEmulator(
      'ppsspp',
      base: PpssppSaveStrategy(_FixedDirs(dir), identify: (path, {platform}) async => null),
      emulatorDir: () => dir,
      states: states,
      unitsDir: p.join(tmp.path, 'u'),
    )!;
    expect(s, isA<StateSyncCapable>());
    final psp = Game.fromJson({
      ...gameJson(5, 'Daxter', fsName: 'Daxter (USA).iso'),
      'platform_slug': 'psp',
      'title_id': 'UCUS98618',
    });
    final st = s as StateSyncCapable;
    expect(await st.stateDirectory(psp, r'D:\roms\psp\Daxter (USA).iso'), p.join(dir, 'PSP', 'PPSSPP_STATE'));
    expect((await st.stateFileMatcher(psp, r'D:\roms\psp\Daxter (USA).iso'))!('UCUS98618_1.00_0.ppst'), isTrue);
  });

  test("Dolphin (#60): sigil syncs GameCube saves, the states go through Dolphin's own strategy", () async {
    final dir = p.join(tmp.path, 'emulators', 'dolphin');
    io.Directory(dir).createSync(recursive: true);
    final s = SigilSaveStrategy.forEmulator(
      'dolphin',
      base: DolphinSaveStrategy(_FixedDirs(dir), identify: (path, {platform}) async => null),
      emulatorDir: () => dir,
      states: states,
      unitsDir: p.join(tmp.path, 'u'),
    )!;
    expect(s, isA<StateSyncCapable>());
    final gc = Game.fromJson({
      ...gameJson(6, 'Zelda', fsName: 'Zelda.rvz'),
      'platform_slug': 'ngc',
      'save_target': 'GZLE',
    });
    final st = s as StateSyncCapable;
    expect(await st.stateDirectory(gc, r'D:\roms\ngc\Zelda.rvz'), p.join(dir, 'StateSaves'));
    expect((await st.stateFileMatcher(gc, r'D:\roms\ngc\Zelda.rvz'))!('GZLE01.s01'), isTrue);
  });

  test("mGBA (#61): sigil syncs Game Boy saves, the states go through mGBA's own strategy", () async {
    final s = mgba(b: MgbaSaveStrategy(_FixedDirs(emulatorDir)));
    expect(s, isA<StateSyncCapable>());
    final st = s as StateSyncCapable;
    expect((await st.stateFileMatcher(_game('gb'), rom))!('Tetris (World).ss1'), isTrue);
    expect(st.slotOf('Tetris (World).ss4'), const NumberedStateSlot(4));
  });

  test('a state-capable old strategy keeps its save states (the wrapper is StateSyncCapable)', () async {
    final s = SigilSaveStrategy.forEmulator(
      'pcsx2',
      base: _StateBase(),
      emulatorDir: () => emulatorDir,
      states: states,
      unitsDir: p.join(tmp.path, 'u'),
    )!;
    expect(s, isA<StateSyncCapable>());
    final st = s as StateSyncCapable;
    expect(await st.stateDirectory(_game('ps2'), 'x'), r'C:\states');
    expect((await st.stateFileMatcher(_game('ps2'), 'x'))!('x.p2s'), isTrue);
  });

  test("RomM's ids reach sigil (title_id, save_target and its layout), with the emulator's options", () async {
    SigilSyncCall? seen;
    io.File(p.join(tmp.path, 'emulators', 'pcsx2', 'PCSX2', 'inis', 'PCSX2.ini'))
      ..createSync(recursive: true)
      ..writeAsStringSync('[MemoryCards]\nSlot1_Filename = Mine.ps2\n');
    final s = SigilSaveStrategy.forEmulator(
      'pcsx2',
      base: _StateBase(),
      emulatorDir: () => p.join(tmp.path, 'emulators', 'pcsx2'),
      states: states,
      unitsDir: p.join(tmp.path, 'u'),
      collect: (call) async {
        seen = call;
        return const SigilCollected(
          artifact: 'x',
          data: null,
          contentHash: '',
          identityHash: '',
          changed: false,
          state: null,
          unowned: [],
          restoreAgain: false,
        );
      },
    )!;
    final game = Game.fromJson({
      ...gameJson(7, 'Ace Combat 5', fsName: 'Ace Combat 5 (USA).chd'),
      'platform_slug': 'ps2',
      'title_id': 'slus_208.51',
      'save_target': 'BASLUS-20851',
      'save_target_layout': 'folder-prefix',
    });
    await s.getSaveFiles(game, r'D:\roms\ps2\Ace Combat 5 (USA).chd');
    expect(seen!.layout, 'pcsx2_standalone');
    expect(seen!.saveRoot, p.join(tmp.path, 'emulators', 'pcsx2', 'PCSX2'));
    expect(seen!.titleId, 'SLUS-20851');
    expect(seen!.gameIds, ['SLUS-20851']);
    expect(seen!.saveId, 'BASLUS-20851');
    expect(seen!.usage, 1);
    expect(seen!.options, {'Slot1_Filename': 'Mine.ps2'});
  });

  test('PCSX2 with no memory card at all: an empty folder card is made, and the save goes onto it', () async {
    SigilSaveStrategy pcsx2(String dir) => SigilSaveStrategy.forEmulator(
      'pcsx2',
      base: null,
      emulatorDir: () => dir,
      states: SigilStateStore(p.join(dir, 'sigil')),
      unitsDir: p.join(dir, 'units'),
    )!;
    final a = p.join(tmp.path, 'a');
    ensurePcsx2FolderCard(p.join(a, 'PCSX2', 'memcards', 'Mcd001.ps2'));
    io.File(p.join(a, 'PCSX2', 'memcards', 'Mcd001.ps2', 'BASLUS-20328SAVE', 'SAVE.DAT'))
      ..createSync(recursive: true)
      ..writeAsBytesSync(List.filled(4000, 6));
    final game = Game.fromJson({
      ...gameJson(8, 'Game A', fsName: 'Game A (USA).chd'),
      'platform_slug': 'ps2',
      'title_id': 'SLUS-20328',
      'save_target': 'BASLUS-20328',
      'save_target_layout': 'folder-prefix',
    });
    final unit = (await pcsx2(a).getSaveFiles(game, r'D:\roms\Game A (USA).chd')).single;
    final b = p.join(tmp.path, 'b'); // a profile whose card is gone
    expect(await pcsx2(b).restoreSave(game, r'D:\roms\Game A (USA).chd', unit.readAsBytesSync(), 'x.ps2'), isTrue);
    final card = p.join(b, 'PCSX2', 'memcards', 'Mcd001.ps2');
    expect(io.File(p.join(card, '_pcsx2_superblock')).existsSync(), isTrue, reason: 'a folder card');
    expect(io.File(p.join(card, 'BASLUS-20328SAVE', 'SAVE.DAT')).readAsBytesSync(), List.filled(4000, 6));
  });

  group('DuckStation names its card after the game database, not the ROM', () {
    final ff7 = Game.fromJson({
      ...gameJson(11, 'Final Fantasy VII', fsName: 'Final Fantasy VII (USA) (Disc 1).chd'),
      'platform_slug': 'psx',
      'title_id': 'SCUS-94163',
    });
    const disc1 = r'D:\roms\psx\Final Fantasy VII (USA) (Disc 1).chd';
    late String dir;
    SigilSaveStrategy duck() => SigilSaveStrategy.forEmulator(
      'duckstation',
      base: null,
      emulatorDir: () => dir,
      states: SigilStateStore(p.join(tmp.path, 'st')),
      unitsDir: p.join(tmp.path, 'un'),
      content: (game, romPath) async =>
          (root: dir, stem: 'Final Fantasy VII (USA)', options: const {'Card1Type': 'PerGameTitle'}),
    )!;
    setUp(() {
      dir = p.join(tmp.path, 'duckstation');
      io.File(p.join(dir, 'memcards', 'Final Fantasy VII (USA)_1.mcd'))
        ..createSync(recursive: true)
        ..writeAsBytesSync(
          buildPs1Card([
            (name: 'BASCUS-94163FF7', blocks: [1], fill: 0x33),
          ]),
        );
    });

    test("the database-named card is found and collected", () async {
      expect(await duck().getSaveFiles(ff7, disc1), hasLength(1));
    });

    test('and a restore on a new PC writes the card DuckStation will open', () async {
      final unit = (await duck().getSaveFiles(ff7, disc1)).single.readAsBytesSync();
      io.Directory(p.join(dir, 'memcards')).deleteSync(recursive: true);
      await duck().restoreSave(ff7, disc1, unit, 'x.mcd');
      expect(io.File(p.join(dir, 'memcards', 'Final Fantasy VII (USA)_1.mcd')).existsSync(), isTrue);
    });

    test("on disc 2 the saves are found too: they're under disc 1's code, so both ids go to sigil", () async {
      SigilSyncCall? seen;
      final s = SigilSaveStrategy.forEmulator(
        'duckstation',
        base: null,
        emulatorDir: () => dir,
        states: SigilStateStore(p.join(tmp.path, 'st2')),
        unitsDir: p.join(tmp.path, 'un2'),
        identify: (path, {platform}) async => const SigilId(
          titleId: 'SCUS-94164',
          rawSerial: 'SCUS_941.64',
          saveId: 'BASCUS-94164',
          platform: 'psx',
          fromBinary: true,
        ),
        collect: (call) async {
          seen = call;
          return const SigilCollected(
            artifact: 'x',
            data: null,
            contentHash: '',
            identityHash: '',
            changed: false,
            state: null,
            unowned: [],
            restoreAgain: false,
          );
        },
      )!;
      await s.getSaveFiles(ff7, r'D:\roms\psx\Final Fantasy VII (USA) (Disc 2).chd');
      expect(seen!.titleId, 'SCUS-94164', reason: "this disc's own id");
      expect(seen!.gameIds, containsAll(['SCUS-94163', 'SCUS-94164']));
    });
  });

  test("GameCube: RomM's hex title_id is the game id, its save_target the disc code; the save is found", () async {
    final dir = p.join(tmp.path, 'dolphin');
    final gci = Uint8List(64 + 8192)
      ..setRange(0, 4, 'GZLE'.codeUnits)
      ..setRange(4, 6, '01'.codeUnits)
      ..[6] = 0xFF
      ..setRange(8, 16, 'gczelda2'.codeUnits)
      ..[0x39] = 1;
    io.File(p.join(dir, 'GC', 'USA', 'Card A', '01-GZLE-gczelda2.gci'))
      ..createSync(recursive: true)
      ..writeAsBytesSync(gci);
    final zelda = Game.fromJson({
      ...gameJson(12, 'Zelda', fsName: 'Zelda (USA).rvz'),
      'platform_slug': 'ngc',
      'title_id': '475A4C45',
      'save_target': 'GZLE',
      'save_target_layout': 'file-prefix',
    });
    final s = SigilSaveStrategy.forEmulator(
      'dolphin',
      base: null,
      emulatorDir: () => dir,
      states: states,
      unitsDir: p.join(tmp.path, 'u'),
    )!;
    expect(await s.getSaveFiles(zelda, r'D:\roms\ngc\Zelda (USA).rvz'), hasLength(1));
  });

  group('3DS in Azahar (#330)', () {
    late String dir;
    late SigilSaveStrategy s;
    const zeros = '00000000000000000000000000000000';
    setUp(() {
      dir = p.join(tmp.path, 'azahar');
      s = SigilSaveStrategy.forEmulator(
        'azahar',
        base: null,
        emulatorDir: () => dir,
        states: states,
        unitsDir: p.join(tmp.path, 'u'),
      )!;
    });
    Game kart(Map<String, Object?> ids) =>
        Game.fromJson({...gameJson(15, 'Kart 7', fsName: 'Kart 7.3ds'), 'platform_slug': '3ds', ...ids});
    const rom = r'D:\roms\3ds\Kart 7.3ds';
    final save = Uint8List.fromList([for (var i = 0; i < 4096; i++) (i * 11) & 0xFF]);
    String data() => p.join(dir, 'sdmc', 'Nintendo 3DS', zeros, zeros, 'title', '00040000', '00030800', 'data');
    Uint8List oldZip() {
      // What Azahar's strategy uploaded: data\00000001 zipped with its name.
      final a = Archive()..addFile(ArchiveFile('00000001/system.dat', save.length, save));
      return Uint8List.fromList(ZipEncoder().encodeBytes(a));
    }

    test("the folder Azahar's strategy uploaded comes back under the title's data and goes up again", () async {
      final g = kart({'title_id': '0004000000030800'});
      expect(await s.restoreSave(g, rom, oldZip(), 'Kart 7.zip'), isTrue);
      expect(io.File(p.join(data(), '00000001', 'system.dat')).readAsBytesSync(), save);
      expect(await s.getSaveFiles(g, rom), hasLength(1));
      expect(s.uploadSlotFor(g), 'autosave');
    });

    test("RomM's save_target places it, an update's id counting as the game's", () async {
      final g = kart({'save_target': '0004000e/00030800'});
      expect(await s.restoreSave(g, rom, oldZip(), 'Kart 7.zip'), isTrue);
      expect(io.File(p.join(data(), '00000001', 'system.dat')).existsSync(), isTrue);
    });

    test("deleting this PC's save takes the title's save folder, nothing else", () async {
      final g = kart({'title_id': '0004000000030800'});
      await s.restoreSave(g, rom, oldZip(), 'Kart 7.zip');
      final plan = await s.saveDeletionFor(g, rom);
      expect(plan.folders.map((f) => f.path), [p.join(data(), '00000001')]);
    });

    test("sigil's own unit is left as it is", () {
      final a = Archive()..addFile(ArchiveFile('00040000/00030800/data/00000001/system.dat', save.length, save));
      final unit = Uint8List.fromList(ZipEncoder().encodeBytes(a));
      expect(
        azaharOldUnit(unit, const SigilSyncCall(layout: 'azahar', platform: '3ds', contentPath: '', saveRoot: '')),
        same(unit),
      );
    });
  });

  group('Wii in Dolphin (#330)', () {
    late String dir;
    late SigilSaveStrategy s;
    setUp(() {
      dir = p.join(tmp.path, 'dolphin');
      s = SigilSaveStrategy.forEmulator(
        'dolphin',
        base: null,
        emulatorDir: () => dir,
        states: states,
        unitsDir: p.join(tmp.path, 'u'),
      )!;
    });
    Game wii(Map<String, Object?> ids) =>
        Game.fromJson({...gameJson(14, 'Kart', fsName: 'Kart (USA).rvz'), 'platform_slug': 'wii', ...ids});
    const rom = r'D:\roms\wii\Kart (USA).rvz';
    final banner = Uint8List.fromList([for (var i = 0; i < 4096; i++) (i * 7) & 0xFF]);
    final data = Uint8List.fromList([for (var i = 0; i < 2048; i++) (i * 5 + 1) & 0xFF]);
    Uint8List oldZip() {
      // What Dolphin's strategy uploaded: the title folder, rooted at its code.
      final a = Archive()
        ..addFile(ArchiveFile('524d4345/data/banner.bin', banner.length, banner))
        ..addFile(ArchiveFile('524d4345/data/rksys.dat', data.length, data));
      return Uint8List.fromList(ZipEncoder().encodeBytes(a));
    }

    test("a title folder Dolphin's strategy uploaded comes back under RomM's category and goes up again", () async {
      final kart = wii({
        'title_id': '524D4345',
        'save_target': '00010004/524d4345',
        'save_target_layout': 'folder-split',
      });
      expect(await s.restoreSave(kart, rom, oldZip(), 'Kart (USA).zip'), isTrue);
      final folder = p.join(dir, 'Wii', 'title', '00010004', '524d4345', 'data');
      expect(io.File(p.join(folder, 'rksys.dat')).readAsBytesSync(), data);
      expect(io.File(p.join(folder, 'banner.bin')).readAsBytesSync(), banner);
      final up = await s.getSaveFiles(kart, rom);
      expect(up, hasLength(1));
      expect(s.uploadSlotFor(kart), 'autosave');
    });

    test("RomM's 4-letter id and an unreadable disc: the save goes under 00010000", () async {
      final kart = wii({'title_id': 'RMCE'});
      expect(await s.restoreSave(kart, rom, oldZip(), 'Kart (USA).zip'), isTrue);
      expect(io.File(p.join(dir, 'Wii', 'title', '00010000', '524d4345', 'data', 'rksys.dat')).readAsBytesSync(), data);
    });

    test("deleting this PC's save takes the title's data folder, nothing else", () async {
      final kart = wii({
        'title_id': '524D4345',
        'save_target': '00010004/524d4345',
        'save_target_layout': 'folder-split',
      });
      await s.restoreSave(kart, rom, oldZip(), 'Kart (USA).zip');
      final other = io.File(p.join(dir, 'Wii', 'title', '00010000', '525a5445', 'data', 'save.bin'))
        ..createSync(recursive: true)
        ..writeAsBytesSync([1, 2, 3]);
      final plan = await s.saveDeletionFor(kart, rom);
      expect(plan.folders.map((f) => f.path), [p.join(dir, 'Wii', 'title', '00010004', '524d4345', 'data')]);
      expect(plan.folders.any((f) => p.isWithin(f.path, other.path)), isFalse);
    });
  });

  test("PSP: RomM's id as it may send it (ULUS-10064, no save_target) becomes the save folder prefix", () async {
    SigilSyncCall? seen;
    final s = SigilSaveStrategy.forEmulator(
      'ppsspp',
      base: null,
      emulatorDir: () => emulatorDir,
      states: states,
      unitsDir: p.join(tmp.path, 'u'),
      collect: (call) async {
        seen = call;
        return const SigilCollected(
          artifact: 'x',
          data: null,
          contentHash: '',
          identityHash: '',
          changed: false,
          state: null,
          unowned: [],
          restoreAgain: false,
        );
      },
    )!;
    final game = Game.fromJson({
      ...gameJson(13, 'Daxter', fsName: 'Daxter (USA).iso'),
      'platform_slug': 'psp',
      'title_id': 'ULUS-10064',
    });
    await s.getSaveFiles(game, r'D:\roms\psp\Daxter (USA).iso');
    expect((seen!.titleId, seen!.saveId, seen!.usage), ('ULUS10064', 'ULUS10064', 1));
    expect(seen!.gameIds, ['ULUS10064']);
  });

  test("the old strategy's zipping stays for the games it keeps (Wii in Dolphin zips as before)", () {
    final zipping = _Base(); // SaveStrategy's default: zip
    expect(
      SigilSaveStrategy.forEmulator(
        'dolphin',
        base: zipping,
        emulatorDir: () => '',
        states: states,
        unitsDir: '',
      )!.shouldZip,
      isTrue,
    );
  });

  test('a backup made before sigil (a zip of save folders) goes back whole, as sigil reads that shape', () async {
    final dir = p.join(tmp.path, 'ppsspp');
    final old = Archive()
      ..addFile(ArchiveFile.bytes('ULUS10064DATA00/PARAM.SFO', List.filled(4096, 3)))
      ..addFile(ArchiveFile.bytes('ULUS10064DATA00/DATA.BIN', List.filled(20000, 4)));
    final daxter = Game.fromJson({
      ...gameJson(14, 'Daxter', fsName: 'Daxter (USA).iso'),
      'platform_slug': 'psp',
      'title_id': 'ULUS10064',
      'save_target': 'ULUS10064',
      'save_target_layout': 'folder-prefix',
    });
    final s = SigilSaveStrategy.forEmulator(
      'ppsspp',
      base: null,
      emulatorDir: () => dir,
      states: states,
      unitsDir: p.join(tmp.path, 'u'),
    )!;
    expect(
      await s.restoreBackup(
        daxter,
        r'D:\roms\psp\Daxter (USA).iso',
        Uint8List.fromList(ZipEncoder().encodeBytes(old)),
        'b.zip',
      ),
      isTrue,
    );
    expect(
      io.File(p.join(dir, 'PSP', 'SAVEDATA', 'ULUS10064DATA00', 'DATA.BIN')).readAsBytesSync(),
      List.filled(20000, 4),
    );
  });

  test("a collect sigil refuses (a damaged card) is said, not a silent 'nothing to upload'", () async {
    final s = SigilSaveStrategy.forEmulator(
      'mgba',
      base: base,
      emulatorDir: () => emulatorDir,
      states: states,
      unitsDir: p.join(tmp.path, 'u'),
      collect: (call) async => throw const SigilSyncError(-13, 'damaged', problem: 'Tetris (World).sav'),
    )!;
    await expectLater(
      s.getSaveFiles(_game('gb'), rom),
      throwsA(isA<SaveSyncNotPossibleException>().having((e) => e.message, 'message', contains('damaged'))),
    );
  });

  test('Flycast, which had no save strategy, gets one (Dreamcast only)', () {
    final s = SigilSaveStrategy.forEmulator(
      'flycast',
      base: null,
      emulatorDir: () => emulatorDir,
      states: states,
      unitsDir: p.join(tmp.path, 'u'),
    );
    expect(s, isNotNull);
    expect(
      SigilSaveStrategy.forEmulator('ares', base: base, emulatorDir: () => '', states: states, unitsDir: ''),
      isNull,
      reason: 'an emulator sigil does not sync here',
    );
  });
}
