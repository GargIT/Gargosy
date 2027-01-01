import 'dart:io' as io;

import 'package:path/path.dart' as p;

/// A Wii U title id as Cemu's save folder names it, `<high>/<low>` in
/// lowercase hex (`00050000/10143500`): from `0005000010143500`,
/// `00050000/10143500` or `00050000-10143500`; the low half alone is a game
/// (`00050000`). Null when [id] is none of these.
String? wiiUTitlePath(String? id) {
  final clean = id?.trim().toLowerCase();
  if (clean == null || clean.isEmpty) return null;
  final split = RegExp(r'^([0-9a-f]{8})[/\\-]?([0-9a-f]{8})$').firstMatch(clean);
  if (split != null) return '${split[1]}/${split[2]}';
  if (RegExp(r'^[0-9a-f]{8}$').hasMatch(clean)) return '00050000/$clean';
  return null;
}

/// The title id in a Wii U game folder's `meta\meta.xml` (Cemu's unpacked
/// format: `code\`, `content\`, `meta\`), found from [romPath]: the folder
/// itself, or the game folder a file in `code\` lies in. sigil reads ids
/// only from `.wua` archives (its docs/platforms/wiiu.md), so this is the
/// other games' id when RomM has none.
String? wiiUMetaTitleId(String romPath) {
  final start = io.FileSystemEntity.isDirectorySync(romPath) ? romPath : p.dirname(romPath);
  for (final dir in [start, p.dirname(start)]) {
    final meta = io.File(p.join(dir, 'meta', 'meta.xml'));
    if (!meta.existsSync()) continue;
    try {
      final m = RegExp(r'<title_id[^>]*>\s*([0-9A-Fa-f]{16})\s*</title_id>').firstMatch(meta.readAsStringSync());
      if (m != null) return m[1];
    } catch (_) {
      // An unreadable meta.xml: no id from it.
    }
  }
  return null;
}
