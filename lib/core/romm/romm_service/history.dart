part of '../romm_service.dart';

/// RomM 5.5's save history (#341): a game's channels and their snapshots.
mixin _RommHistory on _RommBase {
  /// [gameId]'s save history as RomM tells it on the game. Null when RomM
  /// has none (before 5.5) or the game couldn't be read.
  Future<SaveHistory?> saveHistoryOrNull(String gameId) async {
    try {
      final r = await _dio.get<dynamic>('/api/roms/$gameId', options: _authOptions);
      return r.statusCode == 200 ? SaveHistory.fromGame(r.data) : null;
    } catch (e) {
      debugPrint('[RomM] save history of $gameId not read: $e');
      return null;
    }
  }

  /// A page of [channelId]'s versions, newest first (`GET /api/snapshots`):
  /// [limit] of them (RomM takes at most 100), older than snapshot [before]
  /// when given. Throws when RomM can't be asked.
  Future<List<RommSnapshot>> snapshotsOf(String channelId, {int? before, int limit = 50}) async {
    final r = await _dio.get<dynamic>(
      '/api/snapshots',
      queryParameters: {'channel_id': channelId, 'limit': limit, 'cursor': ?before?.toString()},
      options: _authOptions,
    );
    final data = r.data;
    return [
      if (data is List)
        for (final s in data) ?RommSnapshot.fromJson(s),
    ];
  }

  /// Tells RomM this device now holds snapshot [snapshotId] (`hold=true`),
  /// as after putting its save on this PC. [deviceId] names the device when
  /// the login's token isn't bound to one. Whether RomM took it.
  Future<bool> holdSnapshot(int snapshotId, {String? deviceId}) async {
    try {
      final r = await _dio.get<dynamic>(
        '/api/snapshots/$snapshotId',
        queryParameters: {'hold': true, 'device_id': ?deviceId},
        options: _authOptions,
      );
      return r.statusCode == 200;
    } catch (e) {
      debugPrint('[RomM] snapshot $snapshotId not held: $e');
      return false;
    }
  }

  /// Pins snapshot [snapshotId] for the player, or unpins it
  /// (`PATCH /api/snapshots/{id}`). Whether RomM took it.
  Future<bool> setSnapshotPinned(int snapshotId, bool pinned) async {
    try {
      final r = await _dio.patch<dynamic>(
        '/api/snapshots/$snapshotId',
        data: {'is_pinned': pinned},
        options: _authOptions.copyWith(contentType: 'application/json'),
      );
      return r.statusCode == 200;
    } catch (e) {
      debugPrint('[RomM] snapshot $snapshotId not ${pinned ? 'pinned' : 'unpinned'}: $e');
      return false;
    }
  }

  /// Deletes the player's channel [channelId] (`DELETE /api/channels/{id}`):
  /// RomM keeps its newest and pinned versions as backups. Whether it did.
  Future<bool> deleteChannel(String channelId) async {
    try {
      final r = await _dio.delete<dynamic>('/api/channels/$channelId', options: _authOptions);
      return r.statusCode == 204 || r.statusCode == 200;
    } catch (e) {
      debugPrint('[RomM] channel $channelId not deleted: $e');
      return false;
    }
  }
}
