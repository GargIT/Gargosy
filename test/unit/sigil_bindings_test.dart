import 'dart:ffi';

import 'package:ffi/ffi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gargosy/sigil/sigil_bindings.dart';

void main() {
  // The numbers are MSVC's (x64) for sigil 2.3.0's sigil.h, measured with
  // offsetof/sizeof in a program cl built.
  test('sigil_result has the layout MSVC gives it (x64)', () => expect(sizeOf<SigilResult>(), 492));

  test("the error codes are sigil.h's", () {
    expect(
      [sigilOk, sigilErrNotFound, sigilErrConflict, sigilErrDamaged, sigilErrKeysIncompatible],
      [0, -5, -9, -13, -17],
    );
  });

  test('the text fields read up to the first NUL, and the field offsets are right', () {
    final r = calloc<SigilResult>();
    addTearDown(() => calloc.free(r));
    final bytes = r.cast<Uint8>();
    void put(int offset, String text) {
      for (var i = 0; i < text.length; i++) {
        bytes[offset + i] = text.codeUnitAt(i);
      }
    }

    put(4, 'SLUS-20328'); // title_id
    put(36, 'SLUS_203.28'); // raw_serial
    put(68, 'BASLUS-20328'); // save_id
    bytes[104] = 1; // source: filename
    expect(r.ref.titleIdText, 'SLUS-20328');
    expect(r.ref.rawSerialText, 'SLUS_203.28');
    expect(r.ref.saveIdText, 'BASLUS-20328');
    expect(r.ref.source, 1);
  });

  test("sigil_result's V5 to V7 fields are where MSVC puts them (x64)", () {
    final r = calloc<Uint8>(492).cast<SigilResult>();
    addTearDown(() => calloc.free(r));
    final bytes = r.cast<Uint8>();
    int at(void Function() set) {
      bytes.asTypedList(492).fillRange(0, 492, 0);
      set();
      return bytes.asTypedList(492).indexWhere((b) => b != 0);
    }

    expect(at(() => r.ref.n64Sha256[0] = 1), 218);
    expect(at(() => r.ref.n64Gopher64Name[0] = 1), 283);
    expect(at(() => r.ref.xboxSignatureKey[0] = 1), 307);
    expect(at(() => r.ref.headerTitle[0] = 1), 340);
    expect(at(() => r.ref.genesisRamType = 1), 472);
    expect(at(() => r.ref.discNumber = 1), 484);
    expect(at(() => r.ref.discCount = 1), 488);
  });

  group('sync structs', () {
    test('sizes as MSVC gives them (x64)', () {
      expect(sizeOf<SigilSaveOption>(), 16);
      expect(sizeOf<SigilSaveRequest>(), 120);
      expect(sizeOf<SigilSyncRequest>(), 272);
      expect(sizeOf<SigilSyncResult>(), 1112);
      expect(sizeOf<SigilSyncOtherId>(), 24);
      expect(sizeOf<SigilSaveProfile>(), 128);
    });

    /// Where the field [set] writes lands: the first non-zero byte of a zeroed struct.
    int offsetOf<T extends Struct>(int size, void Function(Pointer<T>) set) {
      final s = calloc<Uint8>(size).cast<T>();
      try {
        set(s);
        final bytes = s.cast<Uint8>();
        for (var i = 0; i < size; i++) {
          if (bytes[i] != 0) return i;
        }
        return -1;
      } finally {
        calloc.free(s);
      }
    }

    final mark = Pointer<Never>.fromAddress(0xAB);

    test('request offsets', () {
      const n = 272;
      expect(offsetOf<SigilSyncRequest>(n, (s) => s.ref.save.layout = mark.cast()), 16);
      expect(offsetOf<SigilSyncRequest>(n, (s) => s.ref.save.listing = mark.cast()), 72);
      expect(offsetOf<SigilSyncRequest>(n, (s) => s.ref.save.open = mark.cast()), 88);
      expect(offsetOf<SigilSyncRequest>(n, (s) => s.ref.save.rootPath = mark.cast()), 104);
      expect(offsetOf<SigilSyncRequest>(n, (s) => s.ref.save.profile = mark.cast()), 112);
      expect(offsetOf<SigilSyncRequest>(n, (s) => s.ref.save.n64Goodname = mark.cast()), 120);
      expect(offsetOf<SigilSyncRequest>(n, (s) => s.ref.gameIds = mark.cast()), 128);
      expect(offsetOf<SigilSyncRequest>(n, (s) => s.ref.state = mark.cast()), 144);
      expect(offsetOf<SigilSyncRequest>(n, (s) => s.ref.overwriteLocal = 0xAB), 160);
      expect(offsetOf<SigilSyncRequest>(n, (s) => s.ref.write = mark.cast()), 168);
      expect(offsetOf<SigilSyncRequest>(n, (s) => s.ref.writeCtx = mark.cast()), 176);
      expect(offsetOf<SigilSyncRequest>(n, (s) => s.ref.claimed = mark.cast()), 184);
      expect(offsetOf<SigilSyncRequest>(n, (s) => s.ref.remove = mark.cast()), 200);
      expect(offsetOf<SigilSyncRequest>(n, (s) => s.ref.companions = mark.cast()), 208);
      expect(offsetOf<SigilSyncRequest>(n, (s) => s.ref.repair = 0xAB), 224);
      expect(offsetOf<SigilSyncRequest>(n, (s) => s.ref.writeAt = mark.cast()), 232);
      expect(offsetOf<SigilSyncRequest>(n, (s) => s.ref.writeFrom = mark.cast()), 240);
      expect(offsetOf<SigilSyncRequest>(n, (s) => s.ref.unitName = mark.cast()), 248);
      expect(offsetOf<SigilSyncRequest>(n, (s) => s.ref.rename = mark.cast()), 256);
      expect(offsetOf<SigilSyncRequest>(n, (s) => s.ref.makeDir = mark.cast()), 264);
    });

    test('result offsets', () {
      const n = 1112;
      expect(offsetOf<SigilSyncResult>(n, (s) => s.ref.artifact[0] = 0xAB), 4);
      expect(offsetOf<SigilSyncResult>(n, (s) => s.ref.shape = 0xAB), 260);
      expect(offsetOf<SigilSyncResult>(n, (s) => s.ref.data = mark.cast()), 264);
      expect(offsetOf<SigilSyncResult>(n, (s) => s.ref.len = 0xAB), 272);
      expect(offsetOf<SigilSyncResult>(n, (s) => s.ref.contentHash[0] = 0xAB), 280);
      expect(offsetOf<SigilSyncResult>(n, (s) => s.ref.identityHash[0] = 0xAB), 313);
      expect(offsetOf<SigilSyncResult>(n, (s) => s.ref.changed = 0xAB), 348);
      expect(offsetOf<SigilSyncResult>(n, (s) => s.ref.conflict = 0xAB), 352);
      expect(offsetOf<SigilSyncResult>(n, (s) => s.ref.state = mark.cast()), 360);
      expect(offsetOf<SigilSyncResult>(n, (s) => s.ref.unowned = mark.cast()), 376);
      expect(offsetOf<SigilSyncResult>(n, (s) => s.ref.restoreAgain = 0xAB), 392);
      expect(offsetOf<SigilSyncResult>(n, (s) => s.ref.problem[0] = 0xAB), 396);
      expect(offsetOf<SigilSyncResult>(n, (s) => s.ref.blocksShort = 0xAB), 908);
      expect(offsetOf<SigilSyncResult>(n, (s) => s.ref.profile[0] = 0xAB), 928);
      expect(offsetOf<SigilSyncResult>(n, (s) => s.ref.hardcoreMarker = 0xAB), 1008);
      expect(offsetOf<SigilSyncResult>(n, (s) => s.ref.unownedChanged = 0xAB), 1016);
      expect(offsetOf<SigilSyncResult>(n, (s) => s.ref.makerProfile[0] = 0xAB), 1024);
      expect(offsetOf<SigilSyncResult>(n, (s) => s.ref.unitSize = 0xAB), 1088);
      expect(offsetOf<SigilSyncResult>(n, (s) => s.ref.otherIds = mark.cast()), 1096);
      expect(offsetOf<SigilSyncResult>(n, (s) => s.ref.otherIdCount = 0xAB), 1104);
    });
  });
}
