import 'dart:ffi';
import 'dart:io' as io;
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;

import 'sigil_bindings.dart';
import 'sigil_engine.dart';
import 'sigil_library.dart';

/// One collect or restore: the emulator (sigil layout), the game, and the
/// folder its saves are in (the save root).
class SigilSyncCall {
  const SigilSyncCall({
    required this.layout,
    required this.platform,
    required this.contentPath,
    required this.saveRoot,
    this.gameIds = const [],
    this.titleId,
    this.rawSerial,
    this.saveId,
    this.usage,
    this.options = const {},
    this.state,
    this.overwriteLocal = false,
    this.repair = false,
    this.claimed = const [],
    this.unitName,
    this.profile,
  });

  /// A copy with [unitName] set: the name RomM stored the unit under.
  SigilSyncCall named(String? unitName) => SigilSyncCall(
    layout: layout,
    platform: platform,
    contentPath: contentPath,
    saveRoot: saveRoot,
    gameIds: gameIds,
    titleId: titleId,
    rawSerial: rawSerial,
    saveId: saveId,
    usage: usage,
    options: options,
    state: state,
    overwriteLocal: overwriteLocal,
    repair: repair,
    claimed: claimed,
    unitName: unitName,
    profile: profile,
  );

  /// sigil's layout id, e.g. `pcsx2_standalone`.
  final String layout;

  /// sigil's platform slug (`ps2`, `psx`, `gamecube`, `psp`, `dreamcast`, `gb`).
  final String platform;

  /// The ROM the emulator loads (only its file name matters to sigil).
  final String contentPath;

  /// The folder sigil reads and writes, and nothing outside it.
  final String saveRoot;

  /// Every id the game's saves may carry (all discs of a set).
  final List<String> gameIds;

  /// The game's id and save name as RomM read them (`title_id`,
  /// `save_target`) and how its saves are laid out (sigil_usage: RomM's
  /// `save_target_layout` in order). Null: sigil reads them from the ROM.
  final String? titleId;

  /// The id as the disc spells it, when it differs from [titleId]
  /// (GameCube: `GZLE`, whose `title_id` is the hex `475A4C45`).
  final String? rawSerial;
  final String? saveId;
  final int? usage;

  /// Emulator settings that change file names (`Slot1_Filename`, ...).
  final Map<String, String> options;

  /// The state blob the last collect or restore for this game returned.
  final Uint8List? state;

  final bool overwriteLocal;
  final bool repair;

  /// Saturn, Sega CD, Dreamcast: unclaimed saves (as collect named them in
  /// [SigilCollected.unowned]) the player said are this game's (#56).
  final List<String> claimed;

  /// Restore: the file name RomM stored the unit under. sigil 2 reads a
  /// unit's kind from its bytes; the name places a save and picks an N64
  /// save's byte order (`.sra`, `.fla`, `.srm` are the emulators' order).
  final String? unitName;

  /// Layouts with profiles (Switch, Wii U, PS3, Xbox 360): the emulator
  /// user whose saves to take, by its folder's name (sigil's
  /// `sigil_save_profile.id`); null lets sigil pick the one the emulator
  /// lists, and refuse (-16) when it lists several.
  final String? profile;
}

/// The sigil layouts that keep saves per emulator user (sigil's
/// docs/save-units.md, "Profiles"), among those Gargosy syncs.
const sigilProfileLayouts = {'cemu', 'eden', 'ryujinx', 'rpcs3', 'xenia_canary'};

/// A user an emulator lists: [id] as its save folder is named, [name] its
/// nickname, empty where the emulator keeps none (Xenia).
class SigilProfile {
  const SigilProfile(this.id, this.name);
  final String id;
  final String name;

  @override
  bool operator ==(Object other) => other is SigilProfile && other.id == id && other.name == name;

  @override
  int get hashCode => Object.hash(id, name);

  @override
  String toString() => name.isEmpty ? id : '$name ($id)';
}

/// What collect gathered.
class SigilCollected {
  const SigilCollected({
    required this.artifact,
    required this.data,
    required this.contentHash,
    required this.identityHash,
    required this.changed,
    required this.state,
    required this.unowned,
    required this.restoreAgain,
    this.newestRead,
    this.reads = const {},
  });

  /// The file name the unit travels under.
  final String artifact;

  /// The unit to upload; null when the game has no saves there.
  final Uint8List? data;

  /// RomM's `content_hash` of the unit.
  final String contentHash;

  /// A hash over the saves themselves (timestamps and placement don't move it).
  final String identityHash;

  /// The saves changed since the last sync (the state passed in).
  final bool changed;

  /// To store once the upload succeeded and pass back next time.
  final Uint8List? state;

  /// Saturn, Sega CD, Dreamcast: the names of the unclaimed saves on a
  /// shared volume. They stay on it (sigil 2 keeps no holding zip).
  final List<String> unowned;

  /// The saves the last restore wrote were overwritten since.
  final bool restoreAgain;

  /// When the newest file sigil read was written: the save's own time
  /// (a card other games share counts too, when sigil opened it).
  final DateTime? newestRead;

  /// Every file sigil read (root-relative) and when it was last written.
  final Map<String, DateTime> reads;
}

/// What restore did.
class SigilRestored {
  const SigilRestored({required this.state, required this.hardcoreMarker});
  final Uint8List? state;

  /// The unit ended in Argosy's old hardcore marker (left out of the saves).
  final bool hardcoreMarker;
}

/// sigil refused a collect or restore; [problem] names the save or file.
class SigilSyncError extends SigilException {
  const SigilSyncError(super.code, super.message, {this.problem = '', this.blocksShort = 0, this.profiles = const []});
  final String problem;
  final int blocksShort;

  /// Layouts with profiles: every user the emulator lists, when sigil gave
  /// them (-16: more than one could take the game's saves).
  final List<SigilProfile> profiles;

  @override
  String toString() => 'sigil: $message ($code)${problem.isEmpty ? '' : ': $problem'}';
}

/// [relative] (as sigil gives it, `/` separated) inside [root], or null when
/// it would leave the root (`..`, an absolute path, a drive).
String? sigilRootPath(String root, String relative) {
  if (relative.isEmpty || p.isAbsolute(relative) || relative.startsWith('/') || relative.startsWith(r'\')) return null;
  if (relative.contains(':')) return null;
  final parts = relative.split(RegExp(r'[/\\]'));
  if (parts.any((s) => s == '..')) return null;
  final full = p.normalize(p.joinAll([root, ...parts.where((s) => s.isNotEmpty && s != '.')]));
  return p.isWithin(p.normalize(root), full) ? full : null;
}

/// Every file directly in [root] and under [subdirs], 12 levels deep, as
/// root-relative `/` paths (sigil's listing). [emptyFolders]: a layout with
/// profiles, where a folder with nothing in it is listed too, ending in `/`
/// (a game's empty save folder travels in its unit).
List<String> sigilListing(String root, List<String> subdirs, {bool emptyFolders = false}) {
  final out = <String>{};
  final dir = io.Directory(root);
  if (!dir.existsSync()) return const [];
  for (final e in dir.listSync()) {
    if (e is io.File) out.add(p.basename(e.path));
  }
  void walk(String rel, int depth) {
    final d = io.Directory(p.join(root, rel));
    if (depth > 12 || !d.existsSync()) return;
    final children = d.listSync();
    if (emptyFolders && children.isEmpty && depth > 1) out.add('$rel/');
    for (final e in children) {
      final child = '$rel/${p.basename(e.path)}';
      if (e is io.File) {
        out.add(child);
      } else if (e is io.Directory) {
        walk(child, depth + 1);
      }
    }
  }

  for (final s in subdirs) {
    walk(s.replaceAll(RegExp(r'/+$'), ''), 1);
  }
  return out.toList()..sort();
}

const _resultRoom = 1024;

/// collect (unit == null) or restore, in the calling isolate.
Object runSigilSync(String lib, SigilSyncCall call, Uint8List? unit) {
  SigilLibrary.path = lib;
  final dll = SigilLibrary.open();
  final strerror = dll.lookupFunction<SigilStrerrorNative, SigilStrerror>('sigil_strerror');
  final subdirsFn = dll.lookupFunction<SigilLayoutSubdirsNative, SigilLayoutSubdirs>('sigil_save_layout_subdirs');
  final fromSlug = dll.lookupFunction<SigilPlatformFromSlugNative, SigilPlatformFromSlug>('sigil_platform_from_slug');
  final extract = dll.lookupFunction<SigilExtractNative, SigilExtract>('sigil_extract_from_path');
  final openFile = dll.lookupFunction<SigilIoOpenNative, SigilIoOpen>('sigil_io_open_file');
  final collect = dll.lookupFunction<SigilCollectNative, SigilCollect>('sigil_collect');
  final restore = dll.lookupFunction<SigilRestoreNative, SigilRestore>('sigil_restore');
  final free = dll.lookupFunction<SigilSyncResultFreeNative, SigilSyncResultFree>('sigil_sync_result_free');
  final root = p.normalize(call.saveRoot);
  DateTime? newest;
  final reads = <String, DateTime>{};

  final open = NativeCallable<SigilSaveOpenFn>.isolateLocal((Pointer<Void> _, Pointer<Utf8> rel) {
    final full = sigilRootPath(root, rel.toDartString());
    if (full == null) return nullptr;
    try {
      final m = io.File(full).lastModifiedSync();
      reads[rel.toDartString()] = m;
      if (newest == null || m.isAfter(newest!)) newest = m;
    } catch (_) {}
    final path = full.toNativeUtf8();
    try {
      return openFile(path);
    } finally {
      malloc.free(path);
    }
  });
  final write = NativeCallable<SigilSaveWriteFn>.isolateLocal((
    Pointer<Void> _,
    Pointer<Utf8> rel,
    Pointer<Uint8> data,
    int len,
  ) {
    final full = sigilRootPath(root, rel.toDartString());
    if (full == null) return -1;
    try {
      io.Directory(p.dirname(full)).createSync(recursive: true);
      final tmp = io.File('$full.gargosy-sigil');
      tmp.writeAsBytesSync(len == 0 ? const <int>[] : data.asTypedList(len), flush: true);
      tmp.renameSync(full);
      return 0;
    } catch (_) {
      return -1;
    }
  }, exceptionalReturn: -1);
  final remove = NativeCallable<SigilSaveRemoveFn>.isolateLocal((Pointer<Void> _, Pointer<Utf8> rel) {
    final relative = rel.toDartString();
    final full = sigilRootPath(root, relative.replaceAll(RegExp(r'/+$'), ''));
    if (full == null || full == root) return -1;
    try {
      if (relative.endsWith('/')) {
        final d = io.Directory(full);
        if (d.existsSync()) d.deleteSync(recursive: true);
      } else {
        final f = io.File(full);
        if (f.existsSync()) f.deleteSync();
      }
      return 0;
    } catch (_) {
      return -1;
    }
  }, exceptionalReturn: -1);

  try {
    return using((arena) {
      Pointer<Utf8> s(String v) => v.toNativeUtf8(allocator: arena);
      Pointer<Pointer<Utf8>> strings(List<String> list) {
        final a = arena<Pointer<Utf8>>(list.isEmpty ? 1 : list.length);
        for (var i = 0; i < list.length; i++) {
          a[i] = s(list[i]);
        }
        return a;
      }

      final layout = s(call.layout);
      final subdirsOut = arena<Pointer<Utf8>>(32);
      final n = subdirsFn(layout, subdirsOut, 32);
      final subdirs = [for (var i = 0; i < (n < 32 ? n : 32); i++) subdirsOut[i].toDartString()];
      final listing = sigilListing(root, subdirs, emptyFolders: sigilProfileLayouts.contains(call.layout));

      // The game's identity: RomM's ids, else read from the ROM by sigil.
      Pointer<SigilResult> result = nullptr;
      if (call.titleId != null) {
        result = arena.allocate<Uint8>(_resultRoom).cast<SigilResult>();
        final r = result.ref
          ..structVersion = sigilResultV7
          ..platform = fromSlug(s(call.platform))
          ..usage = call.usage ?? 0
          ..source = sigilSourceBinary;
        _putText(r.titleId, call.titleId!, 32);
        _putText(r.rawSerial, call.rawSerial ?? call.titleId!, 32);
        _putText(r.saveId, call.saveId ?? call.titleId!, 32);
      } else if (io.File(call.contentPath).existsSync()) {
        final read = arena.allocate<Uint8>(_resultRoom).cast<SigilResult>();
        if (extract(s(call.contentPath), fromSlug(s(call.platform)), nullptr, read) == sigilOk) result = read;
      }

      final options = arena<SigilSaveOption>(call.options.isEmpty ? 1 : call.options.length);
      var i = 0;
      for (final e in call.options.entries) {
        options[i].key = s(e.key);
        options[i].value = s(e.value);
        i++;
      }

      final req = arena<SigilSyncRequest>();
      req.ref
        ..structVersion = sigilSyncRequestV5
        ..gameIds = strings(call.gameIds)
        ..gameIdCount = call.gameIds.length
        ..claimed = strings(call.claimed)
        ..claimedCount = call.claimed.length
        ..overwriteLocal = call.overwriteLocal ? 1 : 0
        ..write = write.nativeFunction
        ..remove = remove.nativeFunction
        ..repair = call.repair ? 1 : 0;
      req.ref.save
        ..structVersion = sigilSaveRequestV1
        ..layout = layout
        ..platform = s(call.platform)
        ..contentPath = s(call.contentPath)
        ..result = result
        ..options = options
        ..optionCount = call.options.length
        ..listing = strings(listing)
        ..listingCount = listing.length
        ..open = open.nativeFunction
        ..rootPath = s(root)
        ..profile = call.profile == null ? nullptr : s(call.profile!);
      if (unit != null && call.unitName != null && call.unitName!.isNotEmpty) req.ref.unitName = s(call.unitName!);
      final state = call.state;
      if (state != null && state.isNotEmpty) {
        final buf = arena<Uint8>(state.length)..asTypedList(state.length).setAll(0, state);
        req.ref
          ..state = buf
          ..stateLen = state.length;
      }

      final out = arena<Pointer<SigilSyncResult>>();
      final int code;
      if (unit == null) {
        code = collect(req, out);
      } else {
        final buf = arena<Uint8>(unit.isEmpty ? 1 : unit.length)..asTypedList(unit.length).setAll(0, unit);
        code = restore(req, buf, unit.length, out);
      }
      final res = out.value;
      try {
        if (code != sigilOk) {
          throw SigilSyncError(
            code,
            strerror(code).toDartString(),
            problem: res == nullptr ? '' : sigilText(res.ref.problem, 512),
            blocksShort: res == nullptr ? 0 : res.ref.blocksShort,
            profiles: res == nullptr ? const [] : sigilProfilesAt(res.ref.profiles, res.ref.profileCount),
          );
        }
        if (res == nullptr) throw const SigilSyncError(sigilErrInvalidArg, 'sigil returned no result');
        final r = res.ref;
        if (r.structVersion != sigilSyncResultV4) {
          throw SigilSyncError(sigilErrInvalidArg, 'sigil_sync_result is version ${r.structVersion}');
        }
        Uint8List? bytes(Pointer<Uint8> ptr, int len) =>
            ptr == nullptr ? null : Uint8List.fromList(ptr.asTypedList(len));
        if (unit != null) {
          return SigilRestored(state: bytes(r.state, r.stateLen), hardcoreMarker: r.hardcoreMarker != 0);
        }
        return SigilCollected(
          artifact: sigilText(r.artifact, 256),
          data: bytes(r.data, r.len),
          contentHash: sigilText(r.contentHash, 33),
          identityHash: sigilText(r.identityHash, 33),
          changed: r.changed != 0,
          state: bytes(r.state, r.stateLen),
          unowned: [
            for (var k = 0; k < r.unownedCount; k++) _cString(r.unowned + k * sigilCardNameMax, sigilCardNameMax),
          ],
          restoreAgain: r.restoreAgain != 0,
          newestRead: newest,
          reads: reads,
        );
      } finally {
        if (res != nullptr) free(res);
      }
    });
  } finally {
    open.close();
    write.close();
    remove.close();
  }
}

void _putText(Array<Uint8> field, String text, int length) {
  final bytes = text.codeUnits;
  for (var i = 0; i < length; i++) {
    field[i] = i < bytes.length && i < length - 1 ? bytes[i] : 0;
  }
}

String _cString(Pointer<Uint8> at, int max) {
  final b = <int>[];
  for (var i = 0; i < max; i++) {
    final c = at[i];
    if (c == 0) break;
    b.add(c);
  }
  return String.fromCharCodes(b);
}

/// [count] `sigil_save_profile`s at [at].
List<SigilProfile> sigilProfilesAt(Pointer<SigilSaveProfile> at, int count) => [
  if (at != nullptr)
    for (var i = 0; i < count; i++)
      SigilProfile(sigilText((at + i).ref.id, sigilProfileIdMax), sigilText((at + i).ref.name, sigilProfileNameMax)),
];

/// The users [call]'s emulator lists under its save root (sigil's
/// `sigil_save_profiles`), in the calling isolate; none on a layout
/// without profiles or when the emulator lists none yet.
List<SigilProfile> runSigilProfiles(String lib, SigilSyncCall call) {
  SigilLibrary.path = lib;
  final dll = SigilLibrary.open();
  final subdirsFn = dll.lookupFunction<SigilLayoutSubdirsNative, SigilLayoutSubdirs>('sigil_save_layout_subdirs');
  final openFile = dll.lookupFunction<SigilIoOpenNative, SigilIoOpen>('sigil_io_open_file');
  final list = dll.lookupFunction<SigilSaveProfilesNative, SigilSaveProfiles>('sigil_save_profiles');
  final free = dll.lookupFunction<SigilSaveProfilesFreeNative, SigilSaveProfilesFree>('sigil_save_profiles_free');
  final root = p.normalize(call.saveRoot);
  final open = NativeCallable<SigilSaveOpenFn>.isolateLocal((Pointer<Void> _, Pointer<Utf8> rel) {
    final full = sigilRootPath(root, rel.toDartString());
    if (full == null) return nullptr;
    final path = full.toNativeUtf8();
    try {
      return openFile(path);
    } finally {
      malloc.free(path);
    }
  });
  try {
    return using((arena) {
      Pointer<Utf8> s(String v) => v.toNativeUtf8(allocator: arena);
      final layout = s(call.layout);
      final subdirsOut = arena<Pointer<Utf8>>(32);
      final n = subdirsFn(layout, subdirsOut, 32);
      final subdirs = [for (var i = 0; i < (n < 32 ? n : 32); i++) subdirsOut[i].toDartString()];
      final listing = sigilListing(root, subdirs);
      final paths = arena<Pointer<Utf8>>(listing.isEmpty ? 1 : listing.length);
      for (var i = 0; i < listing.length; i++) {
        paths[i] = s(listing[i]);
      }
      final req = arena<SigilSaveRequest>();
      req.ref
        ..structVersion = sigilSaveRequestV1
        ..layout = layout
        ..platform = s(call.platform)
        ..contentPath = s(call.contentPath)
        ..listing = paths
        ..listingCount = listing.length
        ..open = open.nativeFunction
        ..rootPath = s(root);
      final out = arena<Pointer<SigilSaveProfile>>();
      final count = arena<Size>();
      final code = list(req, out, count);
      if (code == sigilErrUnsupportedFormat) return const <SigilProfile>[];
      if (code != sigilOk) throw SigilSyncError(code, 'sigil_save_profiles failed');
      try {
        return sigilProfilesAt(out.value, count.value);
      } finally {
        if (out.value != nullptr) free(out.value);
      }
    });
  } finally {
    open.close();
  }
}
