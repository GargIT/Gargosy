import 'dart:io' as io;

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../core/emulator/platform_slugs.dart';
import '../core/romm/romm_models.dart';
import '../core/save/save_strategy.dart';
import '../core/save/strategies/eden_save_strategy.dart';
import '../core/save/strategies/retroarch_save_strategy.dart';
import '../core/save/strategies/ryujinx_save_strategy.dart';
import '../core/storage/ini_file.dart';
import '../emulators/pcsx2_folder_card.dart';
import 'old_units.dart';
import 'sigil_sync.dart';

/// An emulator whose saves sigil collects and restores in Gargosy.
class SigilEmulator {
  const SigilEmulator({
    required this.id,
    required this.layout,
    required this.saveRoot,
    required this.platforms,
    this.options = _none,
    this.beforeRestore,
    this.fromOldUnit,
    this.layoutFor,
    this.saveRootFor,
    this.optionsFor,
    this.gameIdFor,
    this.firstUser,
  });

  final String id;

  /// sigil's layout id.
  final String layout;

  /// The save root inside the profile's folder for the emulator.
  final String saveRoot;

  /// The layout for [game] when it depends on the game (RetroArch: the
  /// core it runs with, from [base]); null means sigil doesn't sync it and
  /// [base] keeps it. Unset: [layout] for every game.
  final String? Function(Game game, SaveStrategy? base)? layoutFor;

  /// The save root for a game's [layout] and options, when it isn't
  /// [saveRoot] (RetroArch's LRPS2 keeps its shared cards in
  /// `system\pcsx2\memcards`, a game's own card in `saves\`).
  final String Function(String layout, Map<String, String> options)? saveRootFor;

  /// The options for one game, when they depend on it (RetroArch: the
  /// core's and the game's own `.opt` files over the global ones). Unset:
  /// [options].
  final Map<String, String> Function(String emulatorDir, Game game, String romPath, SaveStrategy? base)? optionsFor;

  /// RomM's platform slugs it syncs → sigil's.
  final Map<String, String> platforms;

  /// The emulator's settings that change save file names, from its config.
  final Map<String, String> Function(String emulatorDir) options;

  /// Readies the save root for a restore (PCSX2: the card it writes to).
  final void Function(String saveRoot, Map<String, String> options)? beforeRestore;

  /// A save this emulator's own strategy uploaded before sigil, in a shape
  /// sigil doesn't read, as one it does (`old_units.dart`).
  final Uint8List Function(Uint8List data, SigilSyncCall call)? fromOldUnit;

  /// The game's title id when the emulator's old strategy has its own way
  /// to it (Switch: RomM's id, the ROM's header, its file name); null
  /// leaves it to RomM's and sigil's.
  final Future<String?> Function(Game game, String romPath, SaveStrategy? base)? gameIdFor;

  /// Layouts with profiles: the user a new install makes at its first start
  /// (Cemu's `80000001`, RPCS3's `00000001`), for a restore before the
  /// emulator lists any. Null where the first user's id is random (Eden's
  /// UUID) or there is none until one is made (Xenia).
  final String? firstUser;

  static Map<String, String> _none(String _) => const {};
}

Map<String, String> _ini(String file, String section, List<String> keys) {
  final f = io.File(file);
  if (!f.existsSync()) return const {};
  try {
    final ini = IniFile(f.readAsStringSync());
    return {
      for (final k in keys)
        if (ini.get(section, k) case final v? when v.trim().isNotEmpty) k: v.trim(),
    };
  } catch (_) {
    return const {};
  }
}

/// The emulators sigil syncs here (spec: stage 2), as sigil's docs/platforms
/// list them.
final sigilEmulators = <String, SigilEmulator>{
  'pcsx2': SigilEmulator(
    id: 'pcsx2',
    layout: 'pcsx2_standalone',
    saveRoot: 'PCSX2',
    platforms: const {'ps2': 'ps2', 'playstation-2': 'ps2', 'playstation2': 'ps2'},
    options: (dir) =>
        _ini(p.join(dir, 'PCSX2', 'inis', 'PCSX2.ini'), 'MemoryCards', const ['Slot1_Filename', 'Slot2_Filename']),
    // With no card at all sigil would write a file card and fail reading it
    // back; Gargosy's PCSX2 cards are folder cards, as a new profile's is.
    beforeRestore: (root, options) {
      final card = p.join(root, 'memcards', options['Slot1_Filename'] ?? 'Mcd001.ps2');
      if (io.FileSystemEntity.typeSync(card) == io.FileSystemEntityType.notFound) ensurePcsx2FolderCard(card);
    },
  ),
  'duckstation': SigilEmulator(
    id: 'duckstation',
    layout: 'duckstation',
    saveRoot: '.',
    platforms: const {'psx': 'psx', 'ps': 'psx', 'ps1': 'psx', 'playstation': 'psx'},
    options: (dir) => _ini(p.join(dir, 'settings.ini'), 'MemoryCards', const ['Card1Type', 'Card2Type']),
  ),
  // sigil 2 (#330): Azahar keeps no profiles; the title's data\ and extdata\
  // under sdmc\Nintendo 3DS\<id0>\<id1>\ in the profile's user folder.
  'azahar': const SigilEmulator(
    id: 'azahar',
    layout: 'azahar',
    saveRoot: '.',
    platforms: {'3ds': '3ds', 'n3ds': '3ds', 'nintendo-3ds': '3ds', 'new-nintendo-3ds': '3ds'},
    fromOldUnit: azaharOldUnit,
  ),
  'dolphin': SigilEmulator(
    id: 'dolphin',
    layout: 'dolphin_standalone',
    saveRoot: '.',
    platforms: const {
      'ngc': 'gamecube',
      'gc': 'gamecube',
      'gamecube': 'gamecube',
      // sigil 2 (#330): Wii saves, one folder per title under
      // Wii\title\<category>\<code>\data, in the same profile folder.
      'wii': 'wii',
    },
    options: (dir) => _ini(p.join(dir, 'Config', 'Dolphin.ini'), 'Core', const ['SlotA', 'MemoryCardSize']),
  ),
  'ppsspp': const SigilEmulator(
    id: 'ppsspp',
    layout: 'ppsspp_standalone',
    saveRoot: '.',
    platforms: {'psp': 'psp', 'playstation-portable': 'psp'},
  ),
  'flycast': SigilEmulator(
    id: 'flycast',
    layout: 'flycast_standalone',
    saveRoot: 'vmu',
    platforms: const {'dc': 'dreamcast', 'dreamcast': 'dreamcast'},
    options: (dir) => _ini(p.join(dir, 'emu.cfg'), 'config', const ['PerGameVmu']),
  ),
  // RetroArch (issue #7): the layout is the game's core without `_libretro`
  // (sigil's rows are named so; a core with no row takes the libretro
  // default, `{stem}.srm`). Only the systems sigil collects and restores
  // for, and that were checked on real files (test/unit/sigil_retroarch_test):
  // SNES, NES and arcade are refused by sigil's sync and stay with
  // RetroArchSaveStrategy.
  'retroarch': SigilEmulator(
    id: 'retroarch',
    layout: '',
    saveRoot: 'saves',
    platforms: const {
      'psx': 'psx',
      'ps': 'psx',
      'ps1': 'psx',
      'playstation': 'psx',
      'ps2': 'ps2',
      'playstation-2': 'ps2',
      'playstation2': 'ps2',
      'n64': 'n64',
      'nintendo-64': 'n64',
      'gb': 'gb',
      'game-boy': 'gb',
      'gbc': 'gbc',
      'game-boy-color': 'gbc',
      // sigil 2 (#330): the default row (`{stem}.srm`) for mGBA's and
      // VBA-M's cores, its own rows for gpSP and VBA Next.
      'gba': 'gba',
      'game-boy-advance': 'gba',
      'game-boy-micro': 'gba',
      // sigil 2 (#330): cartridges take the default row (`{stem}.srm`) in
      // genesis_plus_gx, picodrive and the others.
      'genesis': 'genesis',
      'genesis-slash-megadrive': 'genesis',
      'megadrive': 'genesis',
      'md': 'genesis',
      'sega32': '32x',
      '32x': '32x',
      'sms': 'sms',
      'mastersystem': 'sms',
      'gamegear': 'gamegear',
      'gg': 'gamegear',
      // sigil 2 (#330): the legacy melonDS core's `{stem}.sav`, DeSmuME's
      // `.dsv`, melonDS DS through RetroArch's `{stem}.srm` (the default
      // row). DSi platforms stay out: DSiWare keeps its title data
      // beside the save (RetroArchSaveStrategy.dsiTitleData).
      'nds': 'nds',
      'nintendo-ds': 'nds',
      'ds': 'nds',
      // sigil 2 (#330): backup RAM volumes, shared per BIOS or per game by
      // the core's options; a save on a shared volume no rule gives a game
      // is listed for the player to claim (#56).
      'saturn': 'saturn',
      'segacd': 'segacd',
      'sega-cd': 'segacd',
      'mega-cd': 'segacd',
    },
    layoutFor: (game, base) {
      if (base is! RetroArchSaveStrategy) return null;
      final core = base.coreIdFor(game);
      // A core on these platforms that sigil has no row for writes its own
      // files (DeSmuME 2015, Genesis Plus GX Wide's Sega CD): it stays with
      // RetroArch's strategy.
      final slug = game.platformSlug?.toLowerCase() ?? '';
      final rows = _coreRows[_retroArchPlatforms[slug] ?? _retroArchPlatforms[canonicalPlatformSlug(slug)]];
      if (rows != null && !rows.contains(core)) return null;
      return core;
    },
    // sigil's docs: LRPS2's shared cards are in <system>\pcsx2\memcards;
    // with Shared Memory Cards off, a game's own card is in the save folder.
    saveRootFor: (layout, options) => layout == 'pcsx2' && options['pcsx2_shared_memory_cards'] != 'disabled'
        ? p.join('system', 'pcsx2', 'memcards')
        : 'saves',
    optionsFor: (dir, game, romPath, base) => retroArchCoreOptions(
      dir,
      core: base is RetroArchSaveStrategy ? base.coreFolderFor(game) : null,
      romPath: romPath,
    ),
  ),
  // Standalone melonDS saves the raw `{stem}.sav` in <data>\portable\saves,
  // as the legacy melonDS core does (sigil's `melonds` row).
  'melonds': const SigilEmulator(
    id: 'melonds',
    layout: 'melonds',
    saveRoot: 'portable/saves',
    platforms: {'nds': 'nds', 'nintendo-ds': 'nds', 'ds': 'nds'},
  ),
  // sigil 2 (#330): the emulators that keep saves per user. Each root is the
  // folder holding the emulator's base (sigil's sigil_save_layout_top):
  // Cemu's mlc01\ (started with -m <data>\mlc01), Eden's nand\ in user\,
  // Ryujinx's bis\ and system\, RPCS3's dev_hdd0\, Xenia's content\
  // (--content_root); xemu's drive image (hdd_path in xemu.toml) is in
  // the root itself.
  'cemu': const SigilEmulator(
    id: 'cemu',
    layout: 'cemu',
    saveRoot: '.',
    platforms: {'wiiu': 'wiiu', 'wii-u': 'wiiu', 'nintendo-wii-u': 'wiiu', 'nintendo-wiiu': 'wiiu'},
    fromOldUnit: cemuOldUnit,
    firstUser: '80000001',
  ),
  'eden': const SigilEmulator(
    id: 'eden',
    layout: 'eden',
    saveRoot: 'user',
    platforms: {'switch': 'switch', 'nintendo-switch': 'switch', 'ns': 'switch'},
    gameIdFor: _switchTitleId,
  ),
  'ryujinx': const SigilEmulator(
    id: 'ryujinx',
    layout: 'ryujinx',
    saveRoot: '.',
    platforms: {'switch': 'switch', 'nintendo-switch': 'switch', 'ns': 'switch'},
    fromOldUnit: ryujinxOldUnit,
    gameIdFor: _switchTitleId,
  ),
  'rpcs3': const SigilEmulator(
    id: 'rpcs3',
    layout: 'rpcs3',
    saveRoot: '.',
    platforms: {'ps3': 'ps3', 'playstation-3': 'ps3', 'playstation3': 'ps3'},
    firstUser: '00000001',
  ),
  'xenia_canary': const SigilEmulator(
    id: 'xenia_canary',
    layout: 'xenia_canary',
    saveRoot: '.',
    platforms: {'xbox360': 'xbox360', 'xbox-360': 'xbox360', 'xbla': 'xbox360'},
  ),
  'xemu': const SigilEmulator(
    id: 'xemu',
    layout: 'xemu',
    saveRoot: '.',
    platforms: {'xbox': 'xbox', 'microsoft-xbox': 'xbox'},
    options: _xemuFiles,
  ),
  'mgba': const SigilEmulator(
    id: 'mgba',
    layout: 'mgba_standalone',
    saveRoot: 'saves',
    platforms: {
      'gb': 'gb',
      'game-boy': 'gb',
      'gbc': 'gbc',
      'game-boy-color': 'gbc',
      'gba': 'gba',
      'game-boy-advance': 'gba',
      'game-boy-micro': 'gba',
    },
  ),
};

const _retroArchPlatforms = {
  'nds': 'nds',
  'nintendo-ds': 'nds',
  'ds': 'nds',
  'saturn': 'saturn',
  'segacd': 'segacd',
  'sega-cd': 'segacd',
  'mega-cd': 'segacd',
};

/// sigil's platforms where only some cores have a row: the cores that do
/// (melonDS DS takes the default row, RetroArch's own `{stem}.srm`).
const _coreRows = {
  'nds': {'melonds', 'melondsds', 'desmume'},
  'saturn': {'mednafen_saturn', 'kronos', 'yabause', 'yabasanshiro'},
  'segacd': {'genesis_plus_gx'},
};

/// RetroArch's core options for a game, as RetroArch reads them: the
/// global `retroarch-core-options.cfg` (in `config\` and beside
/// retroarch.cfg), then the core's own `config\<core>\<core>.opt` (where
/// they go when global core options are off, the default), then the
/// content folder's and the game's `.opt`, each over the one before
/// (`key = "value"` lines). sigil looks only at the keys its layout row
/// names (`pcsx2_shared_memory_cards`, `pcsx_rearmed_memcard1`, …).
Map<String, String> retroArchCoreOptions(String emulatorDir, {String? core, String? romPath}) {
  final files = [
    p.join(emulatorDir, 'retroarch-core-options.cfg'),
    p.join(emulatorDir, 'config', 'retroarch-core-options.cfg'),
    if (core != null) ...[
      p.join(emulatorDir, 'config', core, '$core.opt'),
      if (romPath != null) p.join(emulatorDir, 'config', core, '${p.basename(p.dirname(romPath))}.opt'),
      if (romPath != null) p.join(emulatorDir, 'config', core, '${p.basenameWithoutExtension(romPath)}.opt'),
    ],
  ];
  final line = RegExp(r'^\s*([A-Za-z0-9_.-]+)\s*=\s*"([^"]*)"\s*$');
  final out = <String, String>{};
  for (final path in files) {
    final f = io.File(path);
    if (!f.existsSync()) continue;
    try {
      for (final l in f.readAsLinesSync()) {
        if (line.firstMatch(l) case final m?) out[m[1]!] = m[2]!;
      }
    } catch (_) {
      // An unreadable file: the ones before it stand.
    }
  }
  return out;
}

/// xemu's drive and EEPROM (`[sys.files]` in the profile's xemu.toml), by
/// name: sigil's `xemu` row takes the file's name, beside the root.
Map<String, String> _xemuFiles(String dir) {
  final f = io.File(p.join(dir, 'xemu.toml'));
  if (!f.existsSync()) return const {};
  final out = <String, String>{};
  final key = RegExp(r'''^(hdd_path|eeprom_path)\s*=\s*['"](.*)['"]\s*$''');
  try {
    var section = '';
    for (final line in f.readAsLinesSync()) {
      final t = line.trim();
      if (t.startsWith('[')) {
        section = t;
        continue;
      }
      if (section != '[sys.files]') continue;
      final m = key.firstMatch(t);
      final value = m?[2]?.replaceAll(r'\\', r'\').trim();
      if (m != null && value != null && value.isNotEmpty) out[m[1]!] = p.windows.basename(value);
    }
  } catch (_) {
    return const {};
  }
  return out;
}

/// A Switch game's base title id through Eden's or Ryujinx's own reading
/// (RomM's id, the ROM's header, the file name); null when it finds none.
Future<String?> _switchTitleId(Game game, String romPath, SaveStrategy? base) async {
  try {
    if (base is EdenSaveStrategy) return await base.resolveTitleId(romPath, game);
    if (base is RyujinxSaveStrategy) return await base.resolveTitleId(romPath, game);
  } catch (e) {
    debugPrint('[Sigil] ${game.name}: no Switch title id ($e)');
  }
  return null;
}
