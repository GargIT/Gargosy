/// RomM 5.5's save history (#341): a game's sync channels, one playthrough
/// each, and their snapshots, one version per sync. Read from RomM 5.5.2's
/// `ChannelSchema` and `SnapshotSchema` (backend/endpoints/responses/snapshots.py).
library;

import 'package:flutter/foundation.dart';

/// A game's save history as RomM tells it on the game (`/api/roms/{id}`):
/// the channels, and which of the player's saves a snapshot holds.
@immutable
class SaveHistory {
  const SaveHistory({required this.channels, required this.heldSaveIds});

  /// RomM's `user_channels` and `snapshot_save_ids`; null when RomM sends
  /// neither (a RomM before 5.5, which has no channels).
  static SaveHistory? fromGame(Object? json) {
    if (json is! Map || json['user_channels'] is! List) return null;
    final held = json['snapshot_save_ids'];
    return SaveHistory(
      channels: [for (final c in json['user_channels'] as List) ?RommChannel.fromJson(c)],
      heldSaveIds: {
        if (held is List)
          for (final id in held)
            if (id is num) id.toInt(),
      },
    );
  }

  /// The player's own channels first, then other players' public ones.
  final List<RommChannel> channels;

  /// The player's saves a snapshot holds: RomM answers 409 to deleting one
  /// on its own.
  final Set<int> heldSaveIds;

  List<RommChannel> get own => [
    for (final c in channels)
      if (c.isOwn) c,
  ];
}

/// One playthrough of a game on RomM.
@immutable
class RommChannel {
  const RommChannel({
    required this.id,
    required this.label,
    required this.isOwn,
    required this.isPublic,
    required this.snapshotCount,
    this.ownerUsername,
    this.current,
    this.updatedAt,
  });

  static RommChannel? fromJson(Object? json) {
    if (json is! Map || json['id'] is! String) return null;
    final count = json['snapshot_count'];
    return RommChannel(
      id: json['id'] as String,
      label: json['label']?.toString() ?? '',
      isOwn: json['is_own'] == true,
      isPublic: json['is_public'] == true,
      snapshotCount: count is num ? count.toInt() : 0,
      ownerUsername: json['owner_username']?.toString(),
      current: RommSnapshot.fromJson(json['current']),
      updatedAt: _time(json['updated_at']),
    );
  }

  /// A UUID.
  final String id;

  /// The slot's name for a channel RomM made from a slot (`autosave`,
  /// `gargosy`), else what the player named it.
  final String label;
  final bool isOwn;
  final bool isPublic;
  final int snapshotCount;
  final String? ownerUsername;

  /// The newest version; null for an empty channel.
  final RommSnapshot? current;
  final DateTime? updatedAt;
}

/// One version in a channel.
@immutable
class RommSnapshot {
  const RommSnapshot({
    required this.id,
    required this.createdAt,
    this.channelId,
    this.deviceName,
    this.deviceIsOwn = false,
    this.client,
    this.emulator,
    this.isPinned = false,
    this.heldBy = const [],
    this.save,
  });

  static RommSnapshot? fromJson(Object? json) {
    if (json is! Map || json['id'] is! num) return null;
    final device = json['device'];
    final held = json['held_by'];
    return RommSnapshot(
      id: (json['id'] as num).toInt(),
      createdAt: _time(json['created_at']) ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      channelId: json['channel_id']?.toString(),
      deviceName: device is Map ? device['name']?.toString() : null,
      deviceIsOwn: device is Map && device['is_own'] == true,
      client: device is Map ? device['client']?.toString() : null,
      emulator: json['emulator']?.toString(),
      isPinned: json['is_pinned'] == true,
      heldBy: [
        if (held is List)
          for (final h in held)
            if (h is Map && h['device'] is Map && (h['device'] as Map)['name'] is String)
              (h['device'] as Map)['name'] as String,
      ],
      save: SnapshotSave.fromJson(json['save']),
    );
  }

  final int id;
  final DateTime createdAt;
  final String? channelId;

  /// The device that pushed it, as RomM names it; null when RomM doesn't know.
  final String? deviceName;

  /// The device is one of the player's own.
  final bool deviceIsOwn;

  /// The client that pushed it (Gargosy, RomM's web UI, Argosy …).
  final String? client;
  final String? emulator;

  /// Pinned by the player: it outlives RomM's retention.
  final bool isPinned;

  /// The devices that hold this version, by name.
  final List<String> heldBy;

  /// Its save file; null for a snapshot of states only.
  final SnapshotSave? save;

  RommSnapshot withPinned(bool pinned) => RommSnapshot(
    id: id,
    createdAt: createdAt,
    channelId: channelId,
    deviceName: deviceName,
    deviceIsOwn: deviceIsOwn,
    client: client,
    emulator: emulator,
    isPinned: pinned,
    heldBy: heldBy,
    save: save,
  );

  /// The save as RomM's save list gives one, for the restore the Saves tab
  /// already uses: by its id and `download_path`, timed as the snapshot.
  Map<String, dynamic>? asSaveItem() {
    final s = save;
    if (s == null) return null;
    return {
      'id': s.id,
      'file_name': s.fileName,
      'file_size_bytes': s.sizeBytes,
      'content_hash': ?s.contentHash,
      'download_path': s.downloadPath,
      'emulator': s.emulator ?? emulator,
      'channel_id': ?channelId,
      'created_at': createdAt.toUtc().toIso8601String(),
      'updated_at': createdAt.toUtc().toIso8601String(),
    };
  }
}

/// A snapshot's save file.
@immutable
class SnapshotSave {
  const SnapshotSave({
    required this.id,
    required this.fileName,
    required this.sizeBytes,
    required this.downloadPath,
    this.contentHash,
    this.emulator,
  });

  static SnapshotSave? fromJson(Object? json) {
    if (json is! Map || json['id'] is! num || json['download_path'] is! String) return null;
    final size = json['file_size_bytes'];
    return SnapshotSave(
      id: (json['id'] as num).toInt(),
      fileName: json['file_name']?.toString() ?? '',
      sizeBytes: size is num ? size.toInt() : 0,
      downloadPath: json['download_path'] as String,
      contentHash: json['content_hash']?.toString(),
      emulator: json['emulator']?.toString(),
    );
  }

  final int id;
  final String fileName;
  final int sizeBytes;
  final String downloadPath;
  final String? contentHash;
  final String? emulator;
}

DateTime? _time(Object? v) => v is String ? DateTime.tryParse(v) : null;
