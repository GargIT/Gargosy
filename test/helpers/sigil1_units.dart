import 'dart:io' as io;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gargosy/core/save/formats/ps1_memory_card.dart';
import 'package:gargosy/core/save/formats/ps2_memory_card.dart';
import 'package:gargosy/emulators/pcsx2_folder_card.dart';
import 'package:gargosy/sigil/sigil_sync.dart';
import 'package:path/path.dart' as p;

import 'ps1_card_builder.dart';

/// The saves Gargosy syncs through sigil today, one case per emulator and
/// platform (#330). Each was collected once with sigil 1.0.0 (Gargosy before
/// #330, a one-off test over these cases) into
/// `test/fixtures/sigil1/<name>.unit.gz` (gzip; `<name>.name`: the file name RomM
/// would store it under); `sigil1_units_test.dart` restores them
/// with the sigil Gargosy ships and checks the saves came back.
class Sigil1Case {
  const Sigil1Case(this.name, {required this.call, required this.setUp, required this.check, this.prepare});

  /// The fixture's file name, without `.unit`.
  final String name;

  /// The call for a save root [root]; [dir] is a folder the case may put a ROM in.
  final SigilSyncCall Function(String root, String dir) call;

  /// Puts the saves the unit was collected from into [root].
  final void Function(String root) setUp;

  /// Checks [root] holds the saves after a restore into an empty one.
  final void Function(String root) check;

  /// What Gargosy puts in an empty save root before a restore (PCSX2's folder card).
  final void Function(String root)? prepare;
}

Uint8List sigil1Pattern(int seed, int length) =>
    Uint8List.fromList([for (var i = 0; i < length; i++) (seed * 31 + i) & 0xFF]);

void _put(String root, String rel, List<int> bytes) => io.File(p.join(root, rel))
  ..createSync(recursive: true)
  ..writeAsBytesSync(bytes);

Uint8List _read(String root, String rel) => io.File(p.join(root, rel)).readAsBytesSync();

Uint8List _ps2Card(List<(String, int)> saves) => Ps2MemoryCard.parse(Ps2MemoryCard.formatted()).withSaves([
  for (final (name, seed) in saves)
    Ps2CardSave(
      name: name,
      files: [Ps2CardFile(name: 'SAVE.DAT', data: sigil1Pattern(seed, 3000))],
    ),
], (_) => false);

Uint8List _gci(String code, String name, int fill) {
  final b = Uint8List(64 + 8192)..fillRange(64, 64 + 8192, fill);
  b.setRange(0, 4, code.codeUnits);
  b.setRange(4, 6, '01'.codeUnits);
  b[6] = 0xFF;
  b.setRange(8, 8 + name.length, name.codeUnits);
  b[0x39] = 1; // one block (big-endian u16 at 0x38)
  return b;
}

/// A GBC ROM header with MBC3 + timer + RAM + battery, so sigil keeps the clock.
Uint8List _gbcRomWithClock() {
  final rom = Uint8List(32768);
  const logo = [
    0xCE, 0xED, 0x66, 0x66, 0xCC, 0x0D, 0x00, 0x0B, 0x03, 0x73, 0x00, 0x83, 0x00, 0x0C, 0x00, 0x0D, //
    0x00, 0x08, 0x11, 0x1F, 0x88, 0x89, 0x00, 0x0E, 0xDC, 0xCC, 0x6E, 0xE6, 0xDD, 0xDD, 0xD9, 0x99, //
    0xBB, 0xBB, 0x67, 0x63, 0x6E, 0x0E, 0xEC, 0xCC, 0xDD, 0xDC, 0x99, 0x9F, 0xBB, 0xB9, 0x33, 0x3E,
  ];
  rom.setAll(0x104, logo);
  rom.setAll(0x134, 'PM_CRYSTAL'.codeUnits);
  rom[0x143] = 0xC0;
  rom[0x147] = 0x10;
  rom[0x148] = 0x06;
  rom[0x149] = 0x03;
  var check = 0;
  for (var i = 0x134; i <= 0x14C; i++) {
    check = (check - rom[i] - 1) & 0xFF;
  }
  rom[0x14D] = check;
  return rom;
}

final sigil1Cases = <Sigil1Case>[
  Sigil1Case(
    'gb-mgba_standalone',
    call: (root, _) => SigilSyncCall(
      layout: 'mgba_standalone',
      platform: 'gb',
      contentPath: r'D:\roms\gb\Tetris (World).gb',
      saveRoot: root,
    ),
    setUp: (root) => _put(root, 'Tetris (World).sav', sigil1Pattern(1, 32768)),
    check: (root) => expect(_read(root, 'Tetris (World).sav'), sigil1Pattern(1, 32768)),
  ),
  Sigil1Case(
    'gb-gambatte',
    call: (root, _) =>
        SigilSyncCall(layout: 'gambatte', platform: 'gb', contentPath: r'D:\roms\gb\Tetris.gb', saveRoot: root),
    setUp: (root) => _put(root, 'Tetris.srm', sigil1Pattern(3, 8192)),
    check: (root) => expect(_read(root, 'Tetris.srm'), sigil1Pattern(3, 8192)),
  ),
  Sigil1Case(
    'gbc-gambatte-clock',
    call: (root, dir) {
      final rom = io.File(p.join(dir, 'Pokemon Crystal.gbc'));
      if (!rom.existsSync()) rom.writeAsBytesSync(_gbcRomWithClock());
      return SigilSyncCall(layout: 'gambatte', platform: 'gbc', contentPath: rom.path, saveRoot: root);
    },
    setUp: (root) {
      _put(root, 'Pokemon Crystal.srm', sigil1Pattern(6, 32768));
      _put(root, 'Pokemon Crystal.rtc', sigil1Pattern(7, 8));
    },
    check: (root) {
      expect(_read(root, 'Pokemon Crystal.srm'), sigil1Pattern(6, 32768));
      expect(_read(root, 'Pokemon Crystal.rtc'), sigil1Pattern(7, 8));
    },
  ),
  Sigil1Case(
    'n64-mupen64plus_next',
    call: (root, _) => SigilSyncCall(
      layout: 'mupen64plus_next',
      platform: 'n64',
      contentPath: r'D:\roms\n64\Paper Mario (USA).z64',
      saveRoot: root,
    ),
    setUp: (root) => _put(root, 'Paper Mario (USA).srm', sigil1Pattern(8, 296960)),
    check: (root) => expect(_read(root, 'Paper Mario (USA).srm'), sigil1Pattern(8, 296960)),
  ),
  Sigil1Case(
    'psx-duckstation',
    call: (root, _) => SigilSyncCall(
      layout: 'duckstation',
      platform: 'psx',
      contentPath: r'D:\roms\psx\Colin McRae Rally 2.0 (Europe).chd',
      saveRoot: root,
      gameIds: const ['SLES-02605'],
      titleId: 'SLES-02605',
    ),
    setUp: (root) => _put(
      root,
      'memcards/Colin McRae Rally 2.0 (Europe)_1.mcd',
      buildPs1Card([
        (name: 'BESLES-02605CMR2', blocks: [1], fill: 0x42),
      ]),
    ),
    check: (root) {
      final cards = io.Directory(p.join(root, 'memcards')).listSync().whereType<io.File>().toList();
      expect(cards, hasLength(1));
      expect(Ps1MemoryCard.parse(cards.single.readAsBytesSync()).saves.map((s) => s.name), ['BESLES-02605CMR2']);
    },
  ),
  Sigil1Case(
    'psx-pcsx_rearmed',
    call: (root, _) => SigilSyncCall(
      layout: 'pcsx_rearmed',
      platform: 'psx',
      contentPath: r'D:\roms\psx\Final Fantasy VII (USA) (Disc 1).chd',
      saveRoot: root,
      gameIds: const ['SLUS-00594'],
      titleId: 'SLUS-00594',
    ),
    setUp: (root) => _put(
      root,
      'Final Fantasy VII (USA) (Disc 1).srm',
      buildPs1Card([
        (name: 'BASLUS-00594FF7', blocks: [1], fill: 0x33),
      ]),
    ),
    check: (root) => expect(
      Ps1MemoryCard.parse(_read(root, 'Final Fantasy VII (USA) (Disc 1).srm')).saves.map((s) => s.name),
      ['BASLUS-00594FF7'],
    ),
  ),
  Sigil1Case(
    'ps2-pcsx2_standalone',
    call: (root, _) => SigilSyncCall(
      layout: 'pcsx2_standalone',
      platform: 'ps2',
      contentPath: r'D:\roms\ps2\Game A (USA).chd',
      saveRoot: root,
      gameIds: const ['SLUS-20328'],
      titleId: 'SLUS-20328',
      saveId: 'BASLUS-20328',
      usage: 1,
    ),
    prepare: (root) => ensurePcsx2FolderCard(p.join(root, 'memcards', 'Mcd001.ps2')),
    setUp: (root) {
      ensurePcsx2FolderCard(p.join(root, 'memcards', 'Mcd001.ps2'));
      _put(root, 'memcards/Mcd001.ps2/BASLUS-20328SAVE/SAVE.DAT', sigil1Pattern(1, 4000));
      _put(root, 'memcards/Mcd001.ps2/BASLUS-20328SAVE/icon.sys', sigil1Pattern(2, 964));
      _put(root, 'memcards/Mcd001.ps2/BESLES-50123OTHER/SAVE.DAT', sigil1Pattern(7, 5000));
    },
    check: (root) {
      expect(_read(root, 'memcards/Mcd001.ps2/BASLUS-20328SAVE/SAVE.DAT'), sigil1Pattern(1, 4000));
      expect(_read(root, 'memcards/Mcd001.ps2/BASLUS-20328SAVE/icon.sys'), sigil1Pattern(2, 964));
      expect(io.Directory(p.join(root, 'memcards/Mcd001.ps2/BESLES-50123OTHER')).existsSync(), isFalse);
    },
  ),
  Sigil1Case(
    'ps2-lrps2',
    call: (root, _) => SigilSyncCall(
      layout: 'pcsx2',
      platform: 'ps2',
      contentPath: r'D:\roms\ps2\Game A (USA).chd',
      saveRoot: root,
      gameIds: const ['SLUS-20328'],
      titleId: 'SLUS-20328',
      saveId: 'BASLUS-20328',
      usage: 1,
    ),
    setUp: (root) => _put(root, 'Mcd001.ps2', _ps2Card([('BASLUS-20328SAVE', 1), ('BESLES-50123OTHER', 2)])),
    check: (root) {
      final card = Ps2MemoryCard.parse(_read(root, 'Mcd001.ps2'));
      expect(card.saves.map((s) => s.name), ['BASLUS-20328SAVE']);
      expect(card.saves.single.files.single.data, sigil1Pattern(1, 3000));
    },
  ),
  Sigil1Case(
    'gamecube-dolphin_standalone',
    call: (root, _) => SigilSyncCall(
      layout: 'dolphin_standalone',
      platform: 'gamecube',
      contentPath: r'D:\roms\ngc\Zelda (USA).rvz',
      saveRoot: root,
      gameIds: const ['GZLE'],
      titleId: '475A4C45',
      rawSerial: 'GZLE',
      saveId: 'GZLE',
      usage: 3,
    ),
    setUp: (root) {
      _put(root, 'GC/USA/Card A/01-GZLE-gczelda2.gci', _gci('GZLE', 'gczelda2', 0x11));
      _put(root, 'GC/USA/Card A/01-GALE-SuperSmash.gci', _gci('GALE', 'SuperSmash', 0x22));
    },
    check: (root) {
      final dir = io.Directory(p.join(root, 'GC', 'USA', 'Card A'));
      expect(dir.listSync().map((e) => p.basename(e.path)), ['01-GZLE-gczelda2.gci']);
      // The save's blocks; sigil may write the header's own fields again.
      expect(_read(root, 'GC/USA/Card A/01-GZLE-gczelda2.gci').sublist(64), _gci('GZLE', 'gczelda2', 0x11).sublist(64));
    },
  ),
  Sigil1Case(
    'psp-ppsspp_standalone',
    call: (root, _) => SigilSyncCall(
      layout: 'ppsspp_standalone',
      platform: 'psp',
      contentPath: r'D:\roms\psp\Game.iso',
      saveRoot: root,
      gameIds: const ['ULUS10064'],
      titleId: 'ULUS10064',
      saveId: 'ULUS10064',
      usage: 1,
    ),
    setUp: (root) {
      _put(root, 'PSP/SAVEDATA/ULUS10064DATA00/PARAM.SFO', sigil1Pattern(3, 4096));
      _put(root, 'PSP/SAVEDATA/ULUS10064DATA00/DATA.BIN', sigil1Pattern(4, 20000));
      _put(root, 'PSP/SAVEDATA/NPUH10000OTHER/DATA.BIN', sigil1Pattern(5, 100));
    },
    check: (root) {
      expect(_read(root, 'PSP/SAVEDATA/ULUS10064DATA00/PARAM.SFO'), sigil1Pattern(3, 4096));
      expect(_read(root, 'PSP/SAVEDATA/ULUS10064DATA00/DATA.BIN'), sigil1Pattern(4, 20000));
      expect(io.Directory(p.join(root, 'PSP/SAVEDATA/NPUH10000OTHER')).existsSync(), isFalse);
    },
  ),
];
