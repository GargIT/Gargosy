import 'dart:io' as io;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gargosy/sigil/sigil_engine.dart';
import 'package:path/path.dart' as p;

import '../helpers/sigil1_units.dart';

/// Units already on RomM keep restoring after the move to sigil 2 (#330):
/// each fixture was collected by sigil 1.0.0 from the case's saves.
void main() {
  late io.Directory tmp;
  setUp(() => tmp = io.Directory.systemTemp.createTempSync('gargosy-sigil1-'));
  tearDown(() => tmp.deleteSync(recursive: true));

  const fixtures = 'test/fixtures/sigil1';

  test('every case has its sigil 1.0.0 unit', () {
    for (final c in sigil1Cases) {
      expect(io.File(p.join(fixtures, '${c.name}.unit.gz')).existsSync(), isTrue, reason: c.name);
    }
  });

  for (final c in sigil1Cases) {
    test('${c.name}: a unit sigil 1.0.0 collected restores', () async {
      final unit = Uint8List.fromList(
        const GZipDecoder().decodeBytes(io.File(p.join(fixtures, '${c.name}.unit.gz')).readAsBytesSync()),
      );
      final name = io.File(p.join(fixtures, '${c.name}.name')).readAsStringSync();
      final root = p.join(tmp.path, 'root');
      io.Directory(root).createSync();
      c.prepare?.call(root);
      await SigilEngine.restore(c.call(root, tmp.path).named(name), unit);
      c.check(root);
    });

    test('${c.name}: collected again, the saves are the same as sigil 1.0.0 gave', () async {
      final unit = Uint8List.fromList(
        const GZipDecoder().decodeBytes(io.File(p.join(fixtures, '${c.name}.unit.gz')).readAsBytesSync()),
      );
      final from = p.join(tmp.path, 'from');
      io.Directory(from).createSync();
      c.setUp(from);
      final now = await SigilEngine.collect(c.call(from, tmp.path));
      expect(now.data, isNotNull);

      // Restored from the old unit and collected again, the identity is the
      // one sigil 2 gives the same saves: no false change after the move.
      final back = p.join(tmp.path, 'back');
      io.Directory(back).createSync();
      c.prepare?.call(back);
      await SigilEngine.restore(c.call(back, tmp.path), unit);
      final again = await SigilEngine.collect(c.call(back, tmp.path));
      expect(again.identityHash, now.identityHash);
    });
  }
}
