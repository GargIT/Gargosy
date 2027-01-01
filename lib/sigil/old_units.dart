import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'sigil_sync.dart';

/// Saves Gargosy's own strategies uploaded before sigil, in a shape sigil
/// doesn't read, turned into one it does (#330). sigil reads the shapes
/// other clients uploaded before it (`docs/sync.md`, "Units from before
/// sigil"); these are the ones only Gargosy made. Anything else comes back
/// as it is.

/// Azahar's strategy zipped a title's `data\00000001` folder with its name,
/// so the zip holds `00000001/...`; sigil reads a 3DS zip rooted at `data/`
/// and `extdata/`.
Uint8List azaharOldUnit(Uint8List data, SigilSyncCall call) =>
    _rewrite(data, (name) => name.startsWith('00000001/') ? 'data/$name' : null, all: true);

/// Cemu's strategy zipped the whole `mlc01\usr\save\00050000` folder, every
/// game's saves in one zip (`00050000/<low>/user/80000001/...`); sigil reads
/// one game's folder named by its id (`<low>/user/80000001/`, `<low>/meta/`).
/// Only the game's own folder ([SigilSyncCall.saveId]'s low half) is kept.
Uint8List cemuOldUnit(Uint8List data, SigilSyncCall call) {
  final low = call.saveId?.split('/').last.toLowerCase();
  if (low == null || low.isEmpty) return data;
  return _rewrite(data, (name) {
    final parts = name.split('/');
    if (parts.length < 3 || parts[0].toLowerCase() != '00050000' || parts[1].toLowerCase() != low) return null;
    return '$low/${parts.sublist(2).join('/')}';
  }, whenAny: (name) => name.toLowerCase().startsWith('00050000/'));
}

/// Ryujinx's strategy zipped the game's save folder, named by the id
/// Ryujinx's save index gave it (`<id>/0/...` the committed copy, `<id>/1/`
/// the working one, `ExtraData0` …); sigil reads a Switch save as one folder
/// rooted at the title (`<title id>/...`). Only the committed copy is kept.
Uint8List ryujinxOldUnit(Uint8List data, SigilSyncCall call) {
  final title = call.titleId;
  if (title == null || title.isEmpty) return data;
  final index = RegExp(r'^[0-9A-Fa-f]{16}/');
  return _rewrite(data, (name) {
    final parts = name.split('/');
    if (parts.length < 3 || !index.hasMatch(name) || parts[1] != '0') return null;
    return '${title.toUpperCase()}/${parts.sublist(2).join('/')}';
  }, whenAny: index.hasMatch);
}

/// [data]'s files renamed by [rename] (null: left out). Rewritten only
/// when [all] files match, or (with [whenAny]) every file passes it and at
/// least one is kept; otherwise [data] as it is.
Uint8List _rewrite(
  Uint8List data,
  String? Function(String name) rename, {
  bool all = false,
  bool Function(String name)? whenAny,
}) {
  final Archive zip;
  try {
    zip = ZipDecoder().decodeBytes(data);
  } catch (_) {
    return data;
  }
  final files = zip.files.where((f) => f.isFile).toList();
  if (files.isEmpty) return data;
  if (all && !files.every((f) => rename(f.name) != null)) return data;
  if (whenAny != null && !files.every((f) => whenAny(f.name) || rename(f.name) != null)) return data;
  final out = Archive();
  for (final f in files) {
    final name = rename(f.name);
    if (name == null) continue;
    final bytes = f.content as List<int>;
    out.addFile(ArchiveFile(name, bytes.length, bytes)..lastModTime = f.lastModTime);
  }
  if (out.files.isEmpty) return data;
  return Uint8List.fromList(ZipEncoder().encodeBytes(out));
}
