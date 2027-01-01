import 'dart:typed_data';

import 'package:archive/archive.dart';

/// Saves Gargosy's own strategies uploaded before sigil, in a shape sigil
/// doesn't read, turned into one it does (#330). sigil reads the shapes
/// other clients uploaded before it (`docs/sync.md`, "Units from before
/// sigil"); these are the ones only Gargosy made.

/// Azahar's strategy zipped a title's `data\00000001` folder with its name,
/// so the zip holds `00000001/...`; sigil reads a 3DS zip rooted at `data/`
/// and `extdata/`. Anything else comes back as it is.
Uint8List azaharOldUnit(Uint8List data) {
  final Archive zip;
  try {
    zip = ZipDecoder().decodeBytes(data);
  } catch (_) {
    return data;
  }
  final files = zip.files.where((f) => f.isFile).toList();
  if (files.isEmpty || !files.every((f) => f.name.startsWith('00000001/'))) return data;
  final out = Archive();
  for (final f in files) {
    final bytes = f.content as List<int>;
    out.addFile(ArchiveFile('data/${f.name}', bytes.length, bytes)..lastModTime = f.lastModTime);
  }
  return Uint8List.fromList(ZipEncoder().encodeBytes(out));
}
