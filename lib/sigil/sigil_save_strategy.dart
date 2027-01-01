import 'dart:io' as io;

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../core/emulator/platform_slugs.dart';
import '../core/romm/game_id_resolver.dart';
import '../core/romm/romm_models.dart';
import '../core/save/local_save_deletion.dart';
import '../core/save/save_state_info.dart';
import '../core/save/save_strategy.dart';
import '../core/save/state_sync_capable.dart';
import '../core/save/strategies/azahar_save_strategy.dart';
import '../l10n/tr.dart';
import 'rom_game_ids.dart';
import 'sigil_emulators.dart';
import 'sigil_save_deletion.dart';
import 'sigil_engine.dart';
import 'sigil_state_store.dart';
import 'wiiu_title.dart';
import 'sigil_sync.dart';

export 'sigil_emulators.dart';

typedef SigilCollectFn = Future<SigilCollected> Function(SigilSyncCall call);
typedef SigilRestoreFn = Future<SigilRestored> Function(SigilSyncCall call, Uint8List unit);
typedef SigilIdentifyFn = Future<SigilId?> Function(String path, {String? platform});
typedef SigilProfilesFn = Future<List<SigilProfile>> Function(SigilSyncCall call);

/// Where an emulator keeps a game's saves and how it names them, when the
/// emulator's own settings decide that (DuckStation: [root] holding
/// `memcards/`, the card's name [stem], the card types as [options]).
typedef SigilContentFn = Future<({String? root, String? stem, Map<String, String> options})> Function(
  Game game,
  String romPath,
);

/// An emulator's saves through sigil (spec: stage 2): collect gives one
/// unit file for the engine to upload to `autosave`, a download is restored
/// as sigil's unit, and sigil's state is stored only after an upload went
/// through. Games on platforms sigil doesn't sync for the emulator (GBA in
/// mGBA, Wii in Dolphin) and everything that isn't saves (states, the save
/// folder) stay with the emulator's old strategy, [base].
class SigilSaveStrategy extends SaveStrategy {
  SigilSaveStrategy._(
    this.emulator, {
    required this.base,
    required this.emulatorDir,
    required this.states,
    required this.unitsDir,
    SigilCollectFn? collect,
    SigilRestoreFn? restore,
    SigilIdentifyFn? identify,
    SigilProfilesFn? profiles,
    this.content,
  }) : _collect = collect ?? SigilEngine.collect,
       _restore = restore ?? SigilEngine.restore,
       _identify = identify ?? SigilEngine.identify,
       _profiles = profiles ?? SigilEngine.profiles;

  /// sigil's strategy for [emulatorId], wrapping [base]; null when sigil
  /// doesn't sync that emulator here.
  static SigilSaveStrategy? forEmulator(
    String emulatorId, {
    required SaveStrategy? base,
    required String Function() emulatorDir,
    required SigilStateStore states,
    required String unitsDir,
    SigilCollectFn? collect,
    SigilRestoreFn? restore,
    SigilIdentifyFn? identify,
    SigilProfilesFn? profiles,
    SigilContentFn? content,
  }) {
    final emulator = sigilEmulators[emulatorId];
    if (emulator == null) return null;
    if (base is StateSyncCapable) {
      return _SigilStateSaveStrategy(
        emulator,
        base: base,
        emulatorDir: emulatorDir,
        states: states,
        unitsDir: unitsDir,
        collect: collect,
        restore: restore,
        identify: identify,
        profiles: profiles,
        content: content,
      );
    }
    return SigilSaveStrategy._(
      emulator,
      base: base,
      emulatorDir: emulatorDir,
      states: states,
      unitsDir: unitsDir,
      collect: collect,
      restore: restore,
      identify: identify,
      profiles: profiles,
      content: content,
    );
  }

  final SigilEmulator emulator;
  final SaveStrategy? base;
  final SigilStateStore states;
  final String unitsDir;

  /// The profile's folder for the emulator.
  final String Function() emulatorDir;
  final SigilCollectFn _collect;
  final SigilRestoreFn _restore;
  final SigilIdentifyFn _identify;
  final SigilProfilesFn _profiles;

  /// The emulator keeps saves per user (Switch, Wii U, PS3, Xbox 360).
  bool get hasUsers => sigilProfileLayouts.contains(emulator.layout);

  /// The users the emulator lists in this profile's folder, for the player
  /// to say which is theirs (#330); none when it keeps no users or lists
  /// none yet.
  Future<List<SigilProfile>> emulatorUsers() async {
    if (!hasUsers) return const [];
    try {
      return await _profiles(
        SigilSyncCall(
          layout: emulator.layout,
          platform: emulator.platforms.values.first,
          contentPath: '',
          saveRoot: p.normalize(p.join(emulatorDir(), emulator.saveRoot)),
        ),
      );
    } on SigilException catch (e) {
      debugPrint('[Sigil] ${emulator.id}: users not read ($e)');
      return const [];
    }
  }

  /// The user whose saves sync, when the player picked one; null lets
  /// sigil take the only one the emulator lists.
  String? get chosenUser => hasUsers ? states.user(emulator.id) : null;

  /// [id] (a [SigilProfile.id]) is the player's user from now on; null
  /// goes back to the emulator's only one.
  void chooseUser(String? id) {
    if (hasUsers) states.setUser(emulator.id, id);
  }

  /// The emulator's own say on where and under what name the saves are.
  final SigilContentFn? content;

  /// The state of the last collect per game, committed in [afterUpload].
  final _pending = <String, Uint8List>{};

  /// sigil's platform for [game]: its RomM slug, or the system a hardware
  /// variant's slug stands for (`sega-nomad` is `genesis`).
  String? _sigilPlatform(Game game) {
    final slug = game.platformSlug?.toLowerCase();
    // DSi (DSiWare's title data beside the save) isn't sigil's.
    if (slug == null || slug.startsWith('nintendo-dsi')) return null;
    return emulator.platforms[slug] ?? emulator.platforms[canonicalPlatformSlug(slug)];
  }

  /// sigil's layout for [game]: the emulator's, or (RetroArch) its core's.
  String? _layout(Game game) {
    final of = emulator.layoutFor;
    if (of == null) return emulator.layout;
    final layout = of(game, base);
    return layout == null || layout.isEmpty ? null : layout;
  }

  bool _covers(Game game) => _sigilPlatform(game) != null && _layout(game) != null;

  Map<String, String> _options(Game game, String romPath) =>
      emulator.optionsFor?.call(emulatorDir(), game, romPath, base) ?? emulator.options(emulatorDir());

  String _root(Game game, String romPath) {
    final layout = _layout(game);
    final rel = layout == null
        ? emulator.saveRoot
        : (emulator.saveRootFor?.call(layout, _options(game, romPath)) ?? emulator.saveRoot);
    return p.normalize(p.join(emulatorDir(), rel));
  }

  /// A collected state waits for its upload under the game and its layout:
  /// another core's collect (the play screen lists every core) never
  /// replaces it.
  String _pendingKey(Game game) => '${game.id}|${_layout(game)}';

  @override
  SaveStrategy? get wrapped => base;

  @override
  String get strategyId => emulator.id;

  @override
  bool get supportsSaveSync => true;

  /// The old strategy's (Wii in Dolphin zips as before); a sigil unit is
  /// one file, which goes up as it is either way.
  @override
  bool get shouldZip => base?.shouldZip ?? false;

  @override
  String uploadSlotFor(Game game) => _covers(game) ? 'autosave' : (base?.uploadSlotFor(game) ?? 'gargosy');

  @override
  bool restoresUnitsItselfFor(Game game) => _covers(game) || (base?.restoresUnitsItselfFor(game) ?? false);

  @override
  Future<void> afterUpload(Game game, String romPath) async {
    if (!_covers(game)) return base?.afterUpload(game, romPath);
    final state = _pending.remove(_pendingKey(game));
    if (state == null) return;
    states.write(emulator.id, game.id, state);
    // The unit held the claimed saves: sigil's state knows their owner now.
    states.setClaims(emulator.id, game.id, const []);
  }

  @override
  Future<List<String>> unclaimedSavesFor(Game game, String romPath) async {
    if (!_covers(game)) return await base?.unclaimedSavesFor(game, romPath) ?? const [];
    try {
      final call = await _call(game, romPath, state: states.read(emulator.id, game.id), claimed: true);
      return (await _collect(call)).unowned;
    } on SigilSyncError catch (e) {
      debugPrint('[Sigil] ${emulator.id} ${game.name}: unclaimed saves not read ($e)');
      return const [];
    }
  }

  @override
  Future<void> claimSave(Game game, String romPath, String name) async {
    if (!_covers(game)) return base?.claimSave(game, romPath, name);
    final claims = states.claims(emulator.id, game.id);
    if (!claims.contains(name)) states.setClaims(emulator.id, game.id, [...claims, name]);
    debugPrint('[Sigil] ${emulator.id} ${game.name}: claimed $name');
  }

  @override
  Future<String?> saveSyncBlockedReason(Game game, String romPath) async {
    if (!_covers(game)) return base?.saveSyncBlockedReason(game, romPath);
    // LRPS2 on shared cards without a serial: sigil couldn't tell this
    // game's saves from the others', so the old strategy's reason stands.
    if (_layout(game) == 'pcsx2') return base?.saveSyncBlockedReason(game, romPath);
    return null;
  }

  /// Restoring touches a card other games may share: it finishes before launch.
  @override
  Future<bool> pullMustFinishBeforeLaunch(Game game, String romPath) async =>
      await base?.pullMustFinishBeforeLaunch(game, romPath) ?? false;

  /// Platforms whose save is the game's own file, named after the ROM
  /// (Game Boy's `.sav`, RetroArch's `.srm`): what sigil reads for one is
  /// that game's alone.
  static const _ownFilePlatforms = {'gb', 'gbc', 'gba', 'n64', 'genesis', '32x', 'sms', 'gamegear', 'nds'};

  /// Platforms whose emulators keep each game's saves in folders of its
  /// own (the chosen user's and the ones every user shares): what sigil
  /// reads for the game is its save, files and headers.
  static const _ownFolderPlatforms = {'switch', 'wiiu', 'ps3', 'xbox360'};

  /// Gargosy (#94): the files sigil's collect reads for the game, inside
  /// the save root. A Game Boy or N64 save is those files; on a PS1 or PS2
  /// card, in a PCSX2 folder card or PSP's `SAVEDATA`, the game's saves are
  /// the ones on sigil's unit ([planSigilSaveDeletion]). A GameCube card or
  /// a VMU is refused: Gargosy has nothing to take one game's save off them.
  @override
  Future<LocalSaveDeletion> saveDeletionFor(Game game, String romPath) async {
    if (!_covers(game)) {
      final old = base;
      if (old == null) throw SaveSyncNotPossibleException("this emulator's saves can't be deleted from here");
      return old.saveDeletionFor(game, romPath);
    }
    final platform = _sigilPlatform(game);
    if (platform == 'gamecube' || platform == 'dreamcast') {
      throw SaveSyncNotPossibleException(
        "it's on a ${platform == 'gamecube' ? 'memory card' : 'VMU'} other games share, "
        "and Gargosy can't take one game's save off it yet",
      );
    }
    if (platform == 'xbox') {
      throw SaveSyncNotPossibleException(
        tr("it's on the Xbox's hard disk image, and Gargosy can't take one game's save off it yet"),
      );
    }
    if (platform == 'saturn' || platform == 'segacd') {
      throw SaveSyncNotPossibleException(
        tr("it's in backup RAM other games may share, and Gargosy can't take one game's save out of it yet"),
      );
    }
    final SigilSyncCall call;
    final SigilCollected collected;
    try {
      call = await _call(game, romPath, state: states.read(emulator.id, game.id), claimed: true);
      collected = await _collect(call);
    } on SigilSyncError catch (e) {
      throw SaveSyncNotPossibleException(_explain(e, p.basename(romPath)));
    }
    final root = p.normalize(call.saveRoot);
    final read = [
      for (final rel in collected.reads.keys)
        if (!_ownFolderPlatforms.contains(platform) || _inSaveFolders(platform!, rel, call.titleId))
          if (sigilRootPath(root, rel) case final full? when io.File(full).existsSync()) full,
    ];
    if (read.isEmpty) throw SaveSyncNotPossibleException('there is no save on this PC');
    if (_ownFilePlatforms.contains(platform) || _ownFolderPlatforms.contains(platform)) {
      return LocalSaveDeletion(files: [for (final f in read) io.File(f)]);
    }
    return planSigilSaveDeletion(read, collected.data);
  }

  /// [rel] (root-relative, as sigil read it) is in the game's save folders,
  /// not one of the files sigil also reads to know the emulator's users and
  /// where each save is: Eden's `profiles.dat` under `nand\system\`, Ryujinx's
  /// `Profiles.json` and save index, Cemu's `account.dat` under
  /// `usr\save\system\act\`, RPCS3's `localusername`, a Xenia user's
  /// `Account` under `FFFE07D1` (sigil's docs/save-units.md, "Profiles").
  static bool _inSaveFolders(String platform, String rel, String? titleId) {
    final parts = rel.toLowerCase().split('/');
    bool under(List<String> lead) {
      for (var i = 0; i + lead.length < parts.length; i++) {
        var all = true;
        for (var k = 0; k < lead.length && all; k++) {
          all = parts[i + k] == lead[k];
        }
        if (all) return true;
      }
      return false;
    }

    return switch (platform) {
      // The yuzu forks' nand\user\save\, Ryujinx's bis\user\save\.
      'switch' => under(['user', 'save']),
      // mlc01\usr\save\<category>\<low>\, never usr\save\system\.
      'wiiu' => under(['usr', 'save']) && !under(['usr', 'save', 'system']),
      'ps3' => under(['savedata']),
      'xbox360' => titleId != null && parts.contains(titleId.toLowerCase()) && !parts.contains('fffe07d1'),
      _ => false,
    };
  }

  /// The save is gone from this PC: sigil's record of the last sync goes
  /// too, so RomM's save comes back as new, not as a conflict.
  @override
  Future<void> afterSaveDeleted(Game game, String romPath) async {
    if (!_covers(game)) return base?.afterSaveDeleted(game, romPath);
    states.forget(emulator.id, game.id);
  }

  @override
  Future<String?> getSaveDir(Game game, String romPath) async =>
      _covers(game) ? _root(game, romPath) : base?.getSaveDir(game, romPath);

  @override
  Future<List<io.File>> getSaveFiles(
    Game game,
    String romPath, {
    DateTime? sessionStart,
    String syncMode = 'both',
  }) async {
    if (!_covers(game)) return base?.getSaveFiles(game, romPath, sessionStart: sessionStart, syncMode: syncMode) ?? [];
    final SigilCollected collected;
    SigilSyncCall? call;
    try {
      call = await _call(game, romPath, state: states.read(emulator.id, game.id), claimed: true);
      collected = await _collect(call);
    } on SigilSyncError catch (e) {
      // A card sigil can't read is said, not a silent "nothing to upload".
      throw SaveSyncNotPossibleException(_explain(e, p.basename(romPath)));
    }
    final data = collected.data;
    if (data == null) return [];
    if (collected.state != null) _pending[_pendingKey(game)] = collected.state!;
    final dir = io.Directory(p.join(unitsDir, emulator.id, game.id.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_')));
    if (dir.existsSync()) dir.deleteSync(recursive: true);
    dir.createSync(recursive: true);
    final unit = io.File(p.join(dir.path, p.basename(collected.artifact)))..writeAsBytesSync(data, flush: true);
    // The save's own time, for the catalog and the play screen's "newest".
    if (_savedAt(collected, call) case final saved?) unit.setLastModifiedSync(saved);
    debugPrint(
      '[Sigil] ${emulator.id} ${game.name}: unit ${collected.artifact} (${data.length} bytes, '
      '${collected.changed ? 'changed' : 'unchanged'})',
    );
    return [unit];
  }

  @override
  Future<bool> restoreSave(Game game, String destPath, Uint8List data, String filename) async {
    if (!_covers(game)) return base?.restoreSave(game, destPath, data, filename) ?? false;
    try {
      // Only a restore the user chose may replace a save changed on this PC
      // since the last sync (the play screen backs it up first).
      final call = await _call(
        game,
        destPath,
        state: states.read(emulator.id, game.id),
        overwriteLocal: SaveStrategy.isChosenRestore,
      ).then((c) => c.named(filename));

      emulator.beforeRestore?.call(call.saveRoot, call.options);
      final restored = await _restore(call, emulator.fromOldUnit?.call(data, call) ?? data);
      if (restored.state != null) states.write(emulator.id, game.id, restored.state!);
      return true;
    } on SigilSyncError catch (e) {
      if (e.code == -9) {
        throw SaveSyncNotPossibleException(
          "Your save on this PC changed since it last synced, so RomM's save wasn't put in place. "
          "Pick RomM's save on the play screen to use it instead.",
        );
      }
      throw SaveSyncNotPossibleException(_explain(e, filename));
    }
  }

  /// A backup is a zip of the unit file: each goes back through sigil.
  @override
  Future<bool> restoreBackup(Game game, String romPath, Uint8List zipBytes, String zipName) =>
      SaveStrategy.chosenRestore(() => _restoreBackup(game, romPath, zipBytes, zipName));

  Future<bool> _restoreBackup(Game game, String romPath, Uint8List zipBytes, String zipName) async {
    if (!_covers(game)) return base?.restoreBackup(game, romPath, zipBytes, zipName) ?? false;
    final entries = ZipDecoder().decodeBytes(zipBytes).files.where((e) => e.isFile).toList();
    // A backup from before sigil (a zip of save folders, several files) is
    // one of the shapes sigil's restore reads: it goes back whole.
    if (entries.length != 1 || entries.single.name.contains('/')) {
      return restoreSave(game, romPath, zipBytes, zipName);
    }
    var ok = true;
    for (final entry in entries) {
      if (!entry.isFile) continue;
      ok =
          await restoreSave(game, romPath, Uint8List.fromList(entry.content as List<int>), p.basename(entry.name)) &&
          ok;
    }
    return ok;
  }

  /// [claimed]: a collect, which takes the player's claims (#56) along.
  Future<SigilSyncCall> _call(
    Game game,
    String romPath, {
    Uint8List? state,
    bool overwriteLocal = false,
    bool claimed = false,
  }) async {
    final platform = _sigilPlatform(game)!;
    final layout = _layout(game)!;
    final ids = await _ids(game, romPath, platform);
    final hint = await content?.call(game, romPath);
    final stem = hint?.stem;
    return SigilSyncCall(
      layout: layout,
      platform: platform,
      // sigil names a card from the content's file name: the emulator's own
      // card name, as sigil's README suggests (`<name>.cue`), when it has one.
      contentPath: stem == null ? romPath : p.join(p.dirname(romPath), '$stem.cue'),
      saveRoot: hint?.root ?? _root(game, romPath),
      gameIds: ids.gameIds,
      titleId: ids.titleId,
      rawSerial: ids.rawSerial,
      saveId: ids.saveId,
      usage: ids.usage,
      options: {..._options(game, romPath), ...?hint?.options},
      state: state,
      overwriteLocal: overwriteLocal,
      claimed: claimed ? states.claims(emulator.id, game.id) : const [],
      profile: sigilProfileLayouts.contains(layout) ? await _user() : null,
    );
  }

  /// The player's user; else, while the emulator lists none (a new
  /// profile's, before its first start, or one that never wrote its user
  /// file), the one a new install makes: sigil uses an id it doesn't list
  /// as given, so a save goes where the emulator will look.
  Future<String?> _user() async {
    final chosen = states.user(emulator.id);
    if (chosen != null) return chosen;
    final first = emulator.firstUser;
    if (first == null || (await emulatorUsers()).isNotEmpty) return null;
    return first;
  }

  /// The game's ids: RomM's (`title_id`, `save_target`, its layout), else
  /// read from the ROM by sigil. PS1/PS2 serials in their save-folder form.
  Future<({String? titleId, String? rawSerial, String? saveId, int? usage, List<String> gameIds})> _ids(
    Game game,
    String romPath,
    String platform,
  ) async {
    if (_ownFilePlatforms.contains(platform)) {
      return (titleId: null, rawSerial: null, saveId: null, usage: null, gameIds: const <String>[]);
    }
    final disc = platform == 'ps2' || platform == 'psx';
    // RomM reads the first disc (a set's saves are under its code); a later
    // disc's own id is read from the ROM.
    final rommId = disc ? GameIdResolver.clean(game.titleId) : null;
    final setId = rommId == null ? null : RomGameIds.normalizeSerial(rommId);
    String? titleId = disc
        ? GameIdResolver.discSerial(game, romPath)
        : platform == 'psp'
        ? GameIdResolver.discFolderId('sigil ${game.name}', game)
        : platform == 'wii'
        ? _wiiTitleId(game.titleId)
        : GameIdResolver.clean(game.titleId);
    String? saveId = GameIdResolver.clean(game.saveTarget);
    // A Wii save's folder is under its ticket's category (00010004 for a
    // disc that installs a channel), which only the disc says: read it
    // unless RomM gave the whole `<category>/<code>`.
    final wiiFromRomm = platform == 'wii' ? titleId : null;
    if (platform == 'wii' && !(saveId?.contains('/') ?? false)) {
      saveId = null;
      titleId = null;
    }
    int? usage = game.saveTargetLayout?.index;
    String? rawSerial = platform == 'gamecube' ? saveId : null;
    if (platform == '3ds') {
      // The save folder is the title's `<high>/<low>`: RomM's save_target,
      // else its title id, else the ROM's.
      final path = AzaharSaveStrategy.rommTitlePath(game.saveTarget) ?? AzaharSaveStrategy.rommTitlePath(game.titleId);
      saveId = path;
      titleId = path?.replaceAll('/', '').toUpperCase();
      usage ??= 4; // folder-split
    }
    if (platform == 'wiiu') {
      // Cemu's save folder is `<high>/<low>`: RomM's save_target, else its
      // title id, else the game folder's meta.xml; a .wua is read by sigil.
      final path =
          wiiUTitlePath(game.saveTarget) ?? wiiUTitlePath(game.titleId) ?? wiiUTitlePath(wiiUMetaTitleId(romPath));
      saveId = path;
      titleId = path?.split('/').last.toUpperCase();
      if (path != null) usage ??= 4; // folder-split
    }
    if (platform == 'switch') {
      // The base game's id (an update's or a DLC's saves are the game's).
      titleId = (await emulator.gameIdFor?.call(game, romPath, base) ?? titleId)?.toUpperCase();
      if (titleId != null && !RegExp(r'^[0-9A-F]{16}$').hasMatch(titleId)) titleId = null;
      if (titleId != null) saveId ??= titleId;
    }
    if (platform == 'xbox360' || platform == 'xbox') {
      // RomM's id only as the XEX's or XBE's title id, 8 hex digits; the
      // Xbox's folders are named by it in lowercase.
      titleId = titleId?.toUpperCase();
      if (titleId != null && !RegExp(r'^[0-9A-F]{8}$').hasMatch(titleId)) titleId = null;
      if (titleId != null) saveId ??= platform == 'xbox' ? titleId.toLowerCase() : titleId;
    }
    if (platform == 'ps3' && titleId != null) {
      saveId ??= titleId;
      usage ??= 1; // RPCS3 saves: savedata/<id>* folders
    }
    if (platform == 'psp' && titleId != null) {
      saveId ??= titleId;
      usage ??= 1; // PSP saves: SAVEDATA/<id>* folders
    }
    if (titleId == null) {
      final read = await _identify(romPath, platform: platform);
      if (read != null) {
        titleId = disc ? RomGameIds.normalizeSerial(read.titleId) : read.titleId;
        rawSerial = read.rawSerial;
        // RomM's save name is the set's; a later disc keeps it.
        saveId = saveId ?? (read.saveId.isEmpty ? null : read.saveId);
        usage = usage ?? read.usage;
      }
    }
    if (titleId == null && wiiFromRomm != null) {
      // The disc couldn't be read: RomM's id alone, which sigil places
      // under 00010000, where most discs keep their saves.
      titleId = wiiFromRomm;
      saveId = wiiFromRomm.toLowerCase();
      usage ??= 4; // folder-split, as sigil gives a disc
    }
    if (titleId == null) {
      debugPrint('[Sigil] ${emulator.id} ${game.name}: no game id from RomM or the ROM');
      return (titleId: null, rawSerial: null, saveId: null, usage: null, gameIds: const <String>[]);
    }
    // Every id the saves may carry: this disc's and the set's (sigil.h).
    final gameIds = {titleId, ?setId}.toList();
    return (titleId: titleId, rawSerial: rawSerial, saveId: saveId, usage: usage, gameIds: gameIds);
  }

  /// RomM's Wii title id as sigil's, the hex of the disc's 4 ASCII
  /// characters (`RZTE` is `525A5445`); null when it's neither.
  static String? _wiiTitleId(String? id) {
    final clean = GameIdResolver.clean(id);
    if (clean == null) return null;
    if (RegExp(r'^[0-9A-Fa-f]{8}$').hasMatch(clean)) return clean.toUpperCase();
    if (RegExp(r'^[0-9A-Z]{4}$').hasMatch(clean)) {
      return clean.codeUnits.map((c) => c.toRadixString(16).padLeft(2, '0')).join().toUpperCase();
    }
    return null;
  }

  /// When the game's save was written: the newest file sigil read inside
  /// the game's own save folders (their names hold its save or title id),
  /// else the newest of everything it read (a card other games share).
  static DateTime? _savedAt(SigilCollected c, SigilSyncCall? call) {
    final ids = [call?.saveId, call?.titleId, call?.rawSerial].whereType<String>().map((i) => i.toUpperCase());
    DateTime? own;
    for (final e in c.reads.entries) {
      final path = e.key.toUpperCase();
      if (ids.any(path.contains) && (own == null || e.value.isAfter(own))) own = e.value;
    }
    return own ?? c.newestRead;
  }

  static String _explain(SigilSyncError e, String filename) {
    final what = e.problem.isEmpty ? '' : ' (${e.problem.trim()})';
    return switch (e.code) {
      -11 =>
        "$filename doesn't fit on the memory card$what${e.blocksShort > 0 ? ': ${e.blocksShort} blocks short' : ''}.",
      -13 => 'A save file is damaged$what; it was left as it is.',
      -5 || -4 => "sigil can't read $filename as a save of this game$what.",
      -16 when e.profiles.isNotEmpty => tr(
        'The emulator has more than one user ({0}), and Gargosy doesn\'t know which is yours. Pick it under Settings → Emulator settings → Emulator users.',
        [e.profiles.join(', ')],
      ),
      -16 => 'More than one memory card could be the one the emulator uses$what.',
      -10 => 'A save with that name is already there$what.',
      -12 => tr(
        'Another game changed the backup RAM this save goes in since it last synced{0}. Play that game once so its save goes to RomM, then try again.',
        [what],
      ),
      -15 => "The emulator's settings keep no file for part of this save$what.",
      _ => "$filename couldn't be put in place: ${e.message}$what.",
    };
  }
}

/// [SigilSaveStrategy] for an emulator whose old strategy also syncs save
/// states: those stay with it.
class _SigilStateSaveStrategy extends SigilSaveStrategy with StateSyncCapable {
  _SigilStateSaveStrategy(
    super.emulator, {
    required super.base,
    required super.emulatorDir,
    required super.states,
    required super.unitsDir,
    super.collect,
    super.restore,
    super.identify,
    super.profiles,
    super.content,
  }) : super._();

  StateSyncCapable get _states => base! as StateSyncCapable;

  @override
  Future<String> stateDirectory(Game game, String romPath) => _states.stateDirectory(game, romPath);

  @override
  Future<bool Function(String fileName)?> stateFileMatcher(Game game, String romPath) =>
      _states.stateFileMatcher(game, romPath);

  @override
  bool looksLikeValidState(Uint8List bytes) => _states.looksLikeValidState(bytes);

  @override
  StateSlot slotOf(String fileName) => _states.slotOf(fileName);

  @override
  Future<StateFileInfo> describeState(io.File file) => _states.describeState(file);

  @override
  Future<Uint8List?> stateScreenshot(io.File file) => _states.stateScreenshot(file);

  @override
  String? stateCoreFor(Game game) => _states.stateCoreFor(game);

  @override
  String? stateLabelFor(Game game) => _states.stateLabelFor(game);

  @override
  Set<String> get stateLabels => _states.stateLabels;
}
