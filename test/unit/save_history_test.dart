import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gargosy/core/romm/romm_models.dart';
import 'package:gargosy/core/romm/romm_service.dart';
import 'package:gargosy/core/romm/save_history.dart';
import 'package:http_mock_adapter/http_mock_adapter.dart';

/// A snapshot as RomM 5.5.2's SnapshotSchema sends one.
Map<String, dynamic> snapshotJson(int id, {bool pinned = false, Map<String, dynamic>? save}) => {
  'id': id,
  'digest': 'd$id',
  'kind': 'sync',
  'parent_snapshot_id': id - 1,
  'channel_id': 'c0ffee00-0000-4000-8000-000000000001',
  'author_user_id': 3,
  'device': {'id': 'dev-1', 'name': 'Steam Deck', 'client': 'Argosy', 'is_own': true},
  'emulator': 'retroarch-mgba',
  'rom_id': 7,
  'save_target': null,
  'is_hardcore': false,
  'is_pinned': pinned,
  'pin_count': pinned ? 1 : 0,
  'is_public': false,
  'created_at': '2026-12-20T10:00:00Z',
  'held_by': [
    {
      'device': {'id': 'dev-1', 'name': 'Steam Deck', 'client': 'Argosy', 'is_own': true},
      'synced_at': '2026-12-20T10:00:01Z',
    },
  ],
  'save':
      save ??
      {
        'id': 40 + id,
        'file_name': 'Pokemon.srm',
        'file_size_bytes': 32768,
        'content_hash': 'abc',
        'identity_hash': null,
        'shape': 'file',
        'format': null,
        'emulator': 'retroarch-mgba',
        'emulator_version': null,
        'core': 'mgba',
        'core_version': null,
        'download_path': '/api/saves/${40 + id}/content',
        'screenshot': null,
      },
  'states': <String, dynamic>{},
  'thumbnail': null,
};

Map<String, dynamic> channelJson({bool own = true, String label = 'autosave'}) => {
  'id': own ? 'c0ffee00-0000-4000-8000-000000000001' : 'c0ffee00-0000-4000-8000-000000000002',
  'label': label,
  'is_public': !own,
  'is_hardcore': false,
  'is_own': own,
  'owner_username': own ? 'me' : 'sis',
  'current_snapshot_id': 12,
  'rom_id': 7,
  'rom_file_id': 70,
  'created_at': '2026-12-01T10:00:00Z',
  'updated_at': '2026-12-20T10:00:00Z',
  'current': snapshotJson(12),
  'snapshot_count': 12,
};

void main() {
  group('models', () {
    test("a game's history: its channels, own first, and the saves a snapshot holds", () {
      final h = SaveHistory.fromGame({
        'id': 7,
        'user_channels': [channelJson(), channelJson(own: false, label: 'Her run')],
        'snapshot_save_ids': [41, 52],
      })!;
      expect(h.heldSaveIds, {41, 52});
      expect(h.channels, hasLength(2));
      expect(h.own.single.label, 'autosave');
      final c = h.own.single;
      expect(c.snapshotCount, 12);
      expect(c.current!.deviceName, 'Steam Deck');
      expect(c.current!.client, 'Argosy');
      expect(c.current!.heldBy, ['Steam Deck']);
      expect(c.current!.save!.downloadPath, '/api/saves/52/content');
    });

    test('a RomM before 5.5 has no history', () {
      expect(SaveHistory.fromGame({'id': 7, 'user_saves': []}), isNull);
      expect(SaveHistory.fromGame(null), isNull);
    });

    test("a version's save reads as a RomM save item, timed as the snapshot", () {
      final item = RommSnapshot.fromJson(snapshotJson(3))!.asSaveItem()!;
      expect(item['id'], 43);
      expect(item['download_path'], '/api/saves/43/content');
      expect(item['file_name'], 'Pokemon.srm');
      expect(item['emulator'], 'retroarch-mgba');
      expect(item['updated_at'], '2026-12-20T10:00:00.000Z');
    });

    test('a version of states only has no save to put on this PC', () {
      final v = RommSnapshot.fromJson({...snapshotJson(3), 'save': null})!;
      expect(v.save, isNull);
      expect(v.asSaveItem(), isNull);
    });
  });

  group('RommService', () {
    const baseUrl = 'https://romm.example.com';
    late RommService service;
    late DioAdapter adapter;

    setUp(() {
      final dio = Dio(BaseOptions(baseUrl: baseUrl));
      adapter = DioAdapter(dio: dio);
      service = RommService(
        RomMConfig(baseUrl: baseUrl, username: '', password: '', apiKey: 'key'),
        dio: dio,
        skipConnectivityCheck: true,
      );
    });

    test("reads the history from the game", () async {
      adapter.onGet(
        '/api/roms/7',
        (s) => s.reply(200, {
          'id': 7,
          'user_channels': [channelJson()],
          'snapshot_save_ids': [52],
        }),
      );
      final h = await service.saveHistoryOrNull('7');
      expect(h!.heldSaveIds, {52});
    });

    test('a game that fails to load gives no history', () async {
      adapter.onGet('/api/roms/7', (s) => s.reply(500, {'detail': 'boom'}));
      expect(await service.saveHistoryOrNull('7'), isNull);
    });

    test('pages versions by the last one shown', () async {
      adapter.onGet(
        '/api/snapshots',
        (s) => s.reply(200, [snapshotJson(9), snapshotJson(8)]),
        queryParameters: {'channel_id': 'c1', 'limit': 50, 'cursor': '10'},
      );
      final page = await service.snapshotsOf('c1', before: 10);
      expect(page.map((v) => v.id), [9, 8]);
    });

    test('tells RomM this device holds a version', () async {
      adapter.onGet(
        '/api/snapshots/12',
        (s) => s.reply(200, snapshotJson(12)),
        queryParameters: {'hold': true, 'device_id': 'dev-9'},
      );
      expect(await service.holdSnapshot(12, deviceId: 'dev-9'), isTrue);
    });

    test('pins and unpins a version', () async {
      adapter.onPatch(
        '/api/snapshots/12',
        (s) => s.reply(200, snapshotJson(12, pinned: true)),
        data: {'is_pinned': true},
      );
      expect(await service.setSnapshotPinned(12, true), isTrue);
      adapter.onPatch('/api/snapshots/12', (s) => s.reply(403, {'detail': 'no'}), data: {'is_pinned': false});
      expect(await service.setSnapshotPinned(12, false), isFalse);
    });

    test('deletes a channel; a refused delete is false', () async {
      adapter.onDelete('/api/channels/c1', (s) => s.reply(204, null));
      expect(await service.deleteChannel('c1'), isTrue);
      adapter.onDelete('/api/channels/c2', (s) => s.reply(404, {'detail': 'gone'}));
      expect(await service.deleteChannel('c2'), isFalse);
    });
  });
}
