import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../sigil/sigil_profile.dart';
import '../sigil/sigil_save_strategy.dart';
import '../sigil/sigil_sync.dart';
import '../core/emulator/game_launch_service.dart';
import '../core/emulator/strategy_registry.dart';
import '../core/save/backup_repository.dart';
import '../core/save/backup_service.dart';
import '../core/save/resume_service.dart';
import '../core/save/save_sync_service.dart';
import '../core/save/state_sync_service.dart';
import '../emulators/profile_directories.dart';
import '../profiles/backups_index.dart';
import '../profiles/profile_paths.dart';
import '../profiles/profile_preferences.dart';
import '../profiles/profile_providers.dart';
import 'romm_providers.dart';
import '../l10n/tr.dart';

/// Freegosy's save and launch engine, built for the active profile: its own
/// settings, folders, backups and RomM account (spec §4). Null without one.
final _profilePathsProvider = Provider<ProfilePaths?>((ref) {
  final id = ref.watch(activeProfileProvider.select((c) => c?.profile.id));
  return id == null ? null : ProfilePaths(ref.watch(appRootProvider), id);
});

final profilePrefsProvider = Provider<ProfilePreferences?>((ref) {
  final paths = ref.watch(_profilePathsProvider);
  if (paths == null) return null;
  final prefs = ProfilePreferences.open(paths);
  ref.listen(
    activeProfileProvider.select((c) => c?.login.deviceId),
    (_, id) => prefs.deviceId = id,
    fireImmediately: true,
  );
  // The old per-emulator state-sync switches become the one (state-sync plan S0.4).
  migrateStateSyncPref(prefs).catchError((Object e) => debugPrint('[StateSync] switch migration failed: $e'));
  return prefs;
});

final saveDirectoriesProvider = Provider<ProfileSaveDirectories?>((ref) {
  final paths = ref.watch(_profilePathsProvider);
  final prefs = ref.watch(profilePrefsProvider);
  if (paths == null || prefs == null) return null;
  return ProfileSaveDirectories(root: ref.watch(appRootProvider), paths: paths, prefs: prefs);
});

final launchDirectoriesProvider = Provider<ProfileLaunchDirectories?>((ref) {
  final paths = ref.watch(_profilePathsProvider);
  final prefs = ref.watch(profilePrefsProvider);
  if (paths == null || prefs == null) return null;
  final limited = ref.watch(ageLimitProvider.select((l) => l.isOn));
  return ProfileLaunchDirectories(
    root: ref.watch(appRootProvider),
    paths: paths,
    prefs: prefs,
    secrets: ref.watch(secretStoreProvider),
    // A profile under an age limit gets no extra arguments (#234).
    extraArgsAllowed: () => !limited,
  );
});

/// The emulator strategies, seeing the profile's folders as Windows' user
/// folders (as the save code does): no copied code can reach the PC's own
/// Documents or AppData.
final strategyRegistryProvider = Provider<StrategyRegistry?>((ref) {
  final dirs = ref.watch(launchDirectoriesProvider);
  final prefs = ref.watch(profilePrefsProvider);
  final paths = ref.watch(_profilePathsProvider);
  return dirs == null || prefs == null || paths == null
      ? null
      : StrategyRegistry(dirs, prefs, platform: sandboxedPlatform(paths));
});

final saveSyncServiceProvider = Provider<SaveSyncService?>((ref) {
  final romm = ref.watch(rommServiceProvider);
  final dirs = ref.watch(saveDirectoriesProvider);
  final registry = ref.watch(strategyRegistryProvider);
  final prefs = ref.watch(profilePrefsProvider);
  final paths = ref.watch(_profilePathsProvider);
  if (romm == null || dirs == null || registry == null || prefs == null || paths == null) return null;
  return SaveSyncService(
    romm,
    dirs,
    registry,
    prefs,
    platform: sandboxedPlatform(paths),
    wrapSaves: sigilSavesFor(paths),
  );
});

/// What the profile's save sync is busy with ("Uploading Okami's save"),
/// null when idle.
final syncActivityProvider = Provider<ValueListenable<String?>?>((ref) => ref.watch(saveSyncServiceProvider)?.activity);

final backupRepositoryProvider = FutureProvider<BackupRepository?>((ref) async {
  final paths = ref.watch(_profilePathsProvider);
  if (paths == null) return null;
  // The profile's backups\index.json; nothing to open or close.
  return BackupRepository(store: JsonBackupStore(paths));
});

final backupServiceProvider = Provider<BackupService?>((ref) {
  final paths = ref.watch(_profilePathsProvider);
  return paths == null ? null : BackupService(backupsDir: () async => paths.backups);
});

/// Save states on the profile's RomM account (one switch in Settings → Emulator settings).
final stateSyncServiceProvider = Provider<StateSyncService?>((ref) {
  final romm = ref.watch(rommServiceProvider);
  final sync = ref.watch(saveSyncServiceProvider);
  final prefs = ref.watch(profilePrefsProvider);
  final registry = ref.watch(strategyRegistryProvider);
  if (romm == null || sync == null || prefs == null) return null;
  return StateSyncService(
    romm,
    prefs,
    sync.stateStrategyForGame,
    exclusive: <T>(Future<T> Function() body) => sync.exclusive(body, doing: tr('Syncing save states')),
    emulatorSyncs: (id) => registry?.getStrategyById(id)?.supportsStateSync ?? false,
  );
});

/// The states a game can be resumed from (this PC and RomM).
final resumeServiceProvider = Provider<ResumeService?>((ref) {
  final registry = ref.watch(strategyRegistryProvider);
  final sync = ref.watch(saveSyncServiceProvider);
  final prefs = ref.watch(profilePrefsProvider);
  if (registry == null || sync == null || prefs == null) return null;
  final romm = ref.watch(rommServiceProvider);
  final launch = ref.watch(launchDirectoriesProvider);
  final me = ref.watch(activeProfileProvider.select((c) => c?.profile.rommUserId));
  return ResumeService(
    emulatorsFor: registry.getAllStrategiesForSlug,
    resolveSaveStrategy: sync.stateStrategyForGame,
    exclusive: sync.exclusive,
    prefs: prefs,
    api: romm,
    isOffline: () => romm?.isOffline.value == true,
    prepareFolders: launch == null ? null : (e) => launch.ensureDataFolders(e.emulatorId, e.windowsExecutable),
    sharedStates: romm == null || me == null ? null : (id) => romm.getSharedStatesOrNull(id, exceptUserId: me),
  );
});

final gameLaunchServiceProvider = FutureProvider<GameLaunchService?>((ref) async {
  final dirs = ref.watch(launchDirectoriesProvider);
  final registry = ref.watch(strategyRegistryProvider);
  final sync = ref.watch(saveSyncServiceProvider);
  final backups = ref.watch(backupServiceProvider);
  final prefs = ref.watch(profilePrefsProvider);
  // Every dependency watched before the first wait (Riverpod 3).
  final romm = ref.watch(rommServiceProvider);
  final stateSync = ref.watch(stateSyncServiceProvider);
  final repo = await ref.watch(backupRepositoryProvider.future);
  if (dirs == null || registry == null || sync == null || backups == null || prefs == null || repo == null) return null;
  return GameLaunchService(
    directoryService: dirs,
    strategyRegistry: registry,
    saveSyncService: sync,
    backupService: backups,
    backupRepository: repo,
    prefs: prefs,
    rommService: romm,
    stateSyncService: stateSync,
    // Gargosy's own play-time log sends the sessions (`play_time.dart`).
    recordPlaySessions: false,
  );
});

/// #330: sigil's strategy for [emulatorId] when that emulator keeps saves
/// per user of its own (Switch, Wii U, PS3, Xbox 360); null otherwise.
final emulatorUsersStrategyProvider = Provider.family<SigilSaveStrategy?, String>((ref, emulatorId) {
  final s = ref.watch(saveSyncServiceProvider)?.saveStrategyForEmulator(emulatorId);
  return s is SigilSaveStrategy && s.hasUsers ? s : null;
});

/// The users [emulatorId] lists in the profile's folder (#330).
final emulatorUsersProvider = FutureProvider.autoDispose.family<List<SigilProfile>, String>((ref, emulatorId) async {
  final s = ref.watch(emulatorUsersStrategyProvider(emulatorId));
  return s == null ? const <SigilProfile>[] : await s.emulatorUsers();
});
