import 'dart:io' as io;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gargosy/core/romm/romm_models.dart';
import 'package:gargosy/core/save/save_strategy.dart';
import 'package:gargosy/sigil/old_units.dart';
import 'package:gargosy/sigil/sigil_save_strategy.dart';
import 'package:gargosy/sigil/sigil_state_store.dart';
import 'package:gargosy/sigil/sigil_sync.dart';
import 'package:path/path.dart' as p;

import '../helpers/game_fixtures.dart';

/// Eden's `profiles.dat`: a 0x10 header, then 0xC8 per user, its UUID first
/// (the save folder is it with its bytes reversed), its name at 0x28
/// (sigil's src/save_profiles.c `yuzu_profiles`).
Uint8List profilesDat(List<({List<int> uuid, String name})> users) {
  final out = Uint8List(0x10 + 0xC8 * 8);
  for (var i = 0; i < users.length; i++) {
    final at = 0x10 + 0xC8 * i;
    out.setAll(at, users[i].uuid);
    out.setAll(at + 0x28, users[i].name.codeUnits);
  }
  return out;
}

String folderOf(List<int> uuid) => uuid.reversed.map((b) => b.toRadixString(16).padLeft(2, '0')).join().toUpperCase();

void write(String path, List<int> bytes) {
  io.File(path)
    ..parent.createSync(recursive: true)
    ..writeAsBytesSync(bytes);
}

void main() {
  late io.Directory tmp;
  late SigilStateStore states;
  setUp(() {
    tmp = io.Directory.systemTemp.createTempSync('gargosy-sigilprofiles-');
    states = SigilStateStore(p.join(tmp.path, 'sigil'));
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  SigilSaveStrategy strategy(String id, String dir) => SigilSaveStrategy.forEmulator(
    id,
    base: null,
    emulatorDir: () => dir,
    states: states,
    unitsDir: p.join(tmp.path, 'units'),
  )!;

  Game game(String slug, Map<String, Object?> ids) =>
      Game.fromJson({...gameJson(7, 'Game', fsName: 'Game.nsp'), 'platform_slug': slug, ...ids});

  final save = Uint8List.fromList([for (var i = 0; i < 2048; i++) (i * 7) & 0xFF]);

  group('Switch in Eden (#330)', () {
    const title = '0100ABCD12345000';
    final ann = [for (var i = 1; i <= 16; i++) i];
    final bob = [for (var i = 1; i <= 16; i++) 0x40 + i];
    late String dir;
    setUp(() => dir = p.join(tmp.path, 'eden'));
    String users() =>
        p.join(dir, 'user', 'nand', 'system', 'save', '8000000000000010', 'su', 'avators', 'profiles.dat');
    String account(List<int> uuid) =>
        p.join(dir, 'user', 'nand', 'user', 'save', '0000000000000000', folderOf(uuid), title);

    test('one user: collect and restore without asking', () async {
      write(users(), profilesDat([(uuid: ann, name: 'Ann')]));
      write(p.join(account(ann), 'save.bin'), save);
      final s = strategy('eden', dir);
      final g = game('switch', {'title_id': title});
      final unit = await s.getSaveFiles(g, r'D:\roms\switch\Game.nsp');
      expect(unit, hasLength(1));
      io.File(p.join(account(ann), 'save.bin')).deleteSync();
      expect(await s.restoreSave(g, 'x', unit.single.readAsBytesSync(), p.basename(unit.single.path)), isTrue);
      expect(io.File(p.join(account(ann), 'save.bin')).readAsBytesSync(), save);
    });

    test('two users: refused, naming them, until one is picked', () async {
      write(users(), profilesDat([(uuid: ann, name: 'Ann'), (uuid: bob, name: 'Bob')]));
      write(p.join(account(bob), 'save.bin'), save);
      final s = strategy('eden', dir);
      final g = game('switch', {'title_id': title});
      await expectLater(
        s.getSaveFiles(g, 'x'),
        throwsA(isA<SaveSyncNotPossibleException>().having((e) => e.toString(), 'text', contains('Bob'))),
      );
      expect((await s.emulatorUsers()).map((u) => u.name), ['Ann', 'Bob']);
      s.chooseUser(folderOf(bob));
      expect(await s.getSaveFiles(g, 'x'), hasLength(1));
    });

    test("deleting this PC's save takes the game's files, never Eden's list of users", () async {
      write(users(), profilesDat([(uuid: ann, name: 'Ann')]));
      write(p.join(account(ann), 'save.bin'), save);
      final s = strategy('eden', dir);
      final plan = await s.saveDeletionFor(game('switch', {'title_id': title}), 'x');
      expect(plan.files.map((f) => f.path), [p.join(account(ann), 'save.bin')]);
    });

    test("the folder Eden's strategy uploaded comes back as the user's save", () async {
      write(users(), profilesDat([(uuid: ann, name: 'Ann')]));
      final a = Archive()..addFile(ArchiveFile('$title/save.bin', save.length, save));
      final s = strategy('eden', dir);
      final g = game('switch', {'title_id': title});
      expect(await s.restoreSave(g, 'x', Uint8List.fromList(ZipEncoder().encodeBytes(a)), 'Game.zip'), isTrue);
      expect(io.File(p.join(account(ann), 'save.bin')).readAsBytesSync(), save);
    });
  });

  group('Wii U in Cemu (#330)', () {
    late String dir;
    setUp(() => dir = p.join(tmp.path, 'cemu'));
    String folder(String low) => p.join(dir, 'mlc01', 'usr', 'save', '00050000', low);
    Uint8List oldZip() {
      // What Cemu's strategy uploaded: the whole 00050000 folder, every game.
      final a = Archive()
        ..addFile(ArchiveFile('00050000/10143500/user/80000001/save.dat', save.length, save))
        ..addFile(ArchiveFile('00050000/10143500/meta/meta.xml', 5, 'meta!'.codeUnits))
        ..addFile(ArchiveFile('00050000/101c9400/user/80000001/other.dat', 3, [1, 2, 3]));
      return Uint8List.fromList(ZipEncoder().encodeBytes(a));
    }

    test("the old zip of every game restores this game's folder alone, before Cemu made a user", () async {
      final s = strategy('cemu', dir);
      final g = game('wiiu', {'title_id': '0005000010143500'});
      expect(await s.restoreSave(g, 'x', oldZip(), 'Game.zip'), isTrue);
      expect(io.File(p.join(folder('10143500'), 'user', '80000001', 'save.dat')).readAsBytesSync(), save);
      expect(io.Directory(folder('101c9400')).existsSync(), isFalse);
      expect(await s.getSaveFiles(g, 'x'), hasLength(1));
    });

    test("a game folder's meta.xml gives the id when RomM has none", () async {
      final rom = p.join(tmp.path, 'roms', 'wiiu', 'Game');
      write(
        p.join(rom, 'meta', 'meta.xml'),
        '<menu><title_id type="hexBinary" length="8">0005000010143500</title_id></menu>'.codeUnits,
      );
      write(p.join(folder('10143500'), 'user', '80000001', 'save.dat'), save);
      write(
        p.join(dir, 'mlc01', 'usr', 'save', 'system', 'act', '80000001', 'account.dat'),
        'PersistentId=80000001\n'.codeUnits,
      );
      final s = strategy('cemu', dir);
      expect(await s.getSaveFiles(game('wiiu', {}), rom), hasLength(1));
    });
  });

  group('PS3 in RPCS3 (#330)', () {
    late String dir;
    setUp(() => dir = p.join(tmp.path, 'rpcs3'));
    String home(String user) => p.join(dir, 'dev_hdd0', 'home', user);
    Uint8List oldZip() {
      // What RPCS3's strategy uploaded: the game's savedata folders by name.
      final a = Archive()
        ..addFile(ArchiveFile('BLUS31426-SAVE00/SAVE.DAT', save.length, save))
        ..addFile(ArchiveFile('BLUS31426-SAVE00/PARAM.SFO', 4, [0, 0x50, 0x53, 0x46]));
      return Uint8List.fromList(ZipEncoder().encodeBytes(a));
    }

    test("the old zip restores into user 00000001 of a new profile, and goes up again", () async {
      io.Directory(p.join(home('00000001'), 'savedata')).createSync(recursive: true);
      final s = strategy('rpcs3', dir);
      final g = game('ps3', {'title_id': 'BLUS31426'});
      expect(await s.restoreSave(g, 'x', oldZip(), 'Game.zip'), isTrue);
      expect(io.File(p.join(home('00000001'), 'savedata', 'BLUS31426-SAVE00', 'SAVE.DAT')).readAsBytesSync(), save);
      expect(await s.getSaveFiles(g, 'x'), hasLength(1));
    });
  });

  group('Xbox 360 in Xenia (#330)', () {
    const title = '4D5307E6';
    const xuid = 'E030000043414231';
    late String dir;
    setUp(() => dir = p.join(tmp.path, 'xenia'));
    String content(String user) => p.join(dir, 'content', user, title);

    test("a signed-in user's save and its header go up and come back", () async {
      write(p.join(dir, 'content', xuid, 'FFFE07D1', '00010000', xuid, 'Account'), [1, 2, 3]);
      write(p.join(content(xuid), '00000001', 'Save1', 'data.bin'), save);
      final header = Uint8List(0x148)..setAll(0, 'CON '.codeUnits);
      write(p.join(content(xuid), 'Headers', '00000001', 'Save1.header'), header);
      final s = strategy('xenia_canary', dir);
      final g = game('xbox360', {'title_id': title});
      final unit = await s.getSaveFiles(g, 'x');
      expect(unit, hasLength(1));
      io.Directory(content(xuid)).deleteSync(recursive: true);
      expect(await s.restoreSave(g, 'x', unit.single.readAsBytesSync(), p.basename(unit.single.path)), isTrue);
      expect(io.File(p.join(content(xuid), '00000001', 'Save1', 'data.bin')).readAsBytesSync(), save);
    });
  });

  test("deleting an Xbox 360 save takes the save and its header, never the user's Account", () async {
    final dir = p.join(tmp.path, 'xenia');
    const xuid = 'E030000043414231';
    final account = p.join(dir, 'content', xuid, 'FFFE07D1', '00010000', xuid, 'Account');
    write(account, [1, 2, 3]);
    final data = p.join(dir, 'content', xuid, '4D5307E6', '00000001', 'Save1', 'data.bin');
    final header = p.join(dir, 'content', xuid, '4D5307E6', 'Headers', '00000001', 'Save1.header');
    write(data, save);
    write(header, Uint8List(0x148)..setAll(0, 'CON '.codeUnits));
    final plan = await strategy('xenia_canary', dir).saveDeletionFor(game('xbox360', {'title_id': '4D5307E6'}), 'x');
    expect(plan.files.map((f) => f.path).toSet(), {data, header});
  });

  test("Xenia's old zip, without the headers Xenia lists a save by, is refused, saying why", () async {
    final dir = p.join(tmp.path, 'xenia');
    final a = Archive()..addFile(ArchiveFile('00000001/Save1/data.bin', save.length, save));
    final s = strategy('xenia_canary', dir);
    final g = game('xbox360', {'title_id': '4D5307E6'});
    await expectLater(
      s.restoreSave(g, 'x', Uint8List.fromList(ZipEncoder().encodeBytes(a)), 'Game.zip'),
      throwsA(isA<SaveSyncNotPossibleException>()),
    );
  });

  group('Xbox in xemu (#330)', () {
    test("the drive comes from xemu.toml (sigil refuses without it); no image there is nothing to upload", () async {
      final dir = p.join(tmp.path, 'xemu');
      write(p.join(dir, 'xemu.toml'), "[sys.files]\nhdd_path = 'C:\\G\\xbox_hdd.qcow2'\n".codeUnits);
      final s = strategy('xemu', dir);
      final g = game('xbox', {'title_id': '4D530064'});
      expect(await s.getSaveFiles(g, 'x'), isEmpty);
    });
  });

  group('Switch in Ryujinx (#330)', () {
    test("the old zip of the save index's folder comes back as the title's", () {
      final a = Archive()
        ..addFile(ArchiveFile('0000000000000001/0/save.bin', save.length, save))
        ..addFile(ArchiveFile('0000000000000001/1/save.bin', 1, [9]))
        ..addFile(ArchiveFile('0000000000000001/ExtraData0', 1, [9]));
      final out = ZipDecoder().decodeBytes(
        ryujinxOldUnit(
          Uint8List.fromList(ZipEncoder().encodeBytes(a)),
          const SigilSyncCall(
            layout: 'ryujinx',
            platform: 'switch',
            contentPath: '',
            saveRoot: '',
            titleId: '0100abcd12345000',
          ),
        ),
      );
      expect(out.files.map((f) => f.name), ['0100ABCD12345000/save.bin']);
    });
  });
}
