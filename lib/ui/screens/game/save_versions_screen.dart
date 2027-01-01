import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/input/gamepad_service.dart';
import '../../../core/romm/romm_models.dart';
import '../../../core/romm/save_history.dart';
import '../../../core/save/catalog/save_maker.dart';
import '../../../l10n/tr.dart';
import '../../../play/play_controller.dart';
import '../../../play/save_actions.dart';
import '../../../providers/romm_providers.dart';
import '../../shell/backdrop.dart';
import '../../shell/page_top_bar.dart';
import '../../theme/tokens.dart';
import '../../widgets/controller_dialogs.dart';
import '../../widgets/format.dart';
import '../../widgets/g_focusable.dart';
import '../../widgets/hint_bar.dart';
import '../../widgets/save_list/save_labels.dart';
import '../../widgets/save_list/save_row.dart';
import '../../widgets/toast.dart';
import 'save_history_screen.dart';

/// #341: one save history's versions, newest first, a page at a time. A on
/// one: put it on this PC, or pin it (a pinned version outlives RomM's
/// retention); Y pins or unpins.
class SaveVersionsScreen extends ConsumerStatefulWidget {
  const SaveVersionsScreen({super.key, required this.game, required this.channel});
  final Game game;
  final RommChannel channel;

  static Future<void> open(BuildContext context, Game game, RommChannel channel) => Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => SaveVersionsScreen(game: game, channel: channel),
    ),
  );

  /// RomM's page size here (it takes at most 100).
  static const pageSize = 50;

  @override
  ConsumerState<SaveVersionsScreen> createState() => _SaveVersionsScreenState();
}

class _SaveVersionsScreenState extends ConsumerState<SaveVersionsScreen> {
  final _versions = <RommSnapshot>[];
  bool _loading = false;
  bool _more = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final romm = ref.read(rommServiceProvider);
    if (_loading || !_more || romm == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await romm.snapshotsOf(
        widget.channel.id,
        before: _versions.isEmpty ? null : _versions.last.id,
        limit: SaveVersionsScreen.pageSize,
      );
      if (!mounted) return;
      setState(() {
        _versions.addAll(page);
        _more = page.length >= SaveVersionsScreen.pageSize;
      });
    } catch (e) {
      if (mounted) setState(() => _error = tr('RomM did not answer'));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _say(String? reason, String done) {
    if (mounted) showToast(context, reason ?? done, error: reason != null);
  }

  /// The emulator the version goes into: the one that made it when it's
  /// installed, else the one this game plays in. Null, said, when neither.
  Future<SaveMaker?> _targetFor(RommSnapshot v) async {
    final menu = await ref.read(playMenuProvider(PlayMenuKey(widget.game)).future);
    if (menu == null) return null;
    final made = resolveSaveMaker(v.save?.emulator ?? v.emulator, emulatorIds: kKnownEmulatorIds);
    if (made != null && menu.installedIds.contains(made.emulatorId)) return made;
    if (made != null) {
      _say(tr('{0} made this version; install it to put the save on this PC.', [made.emulatorId]), '');
      return null;
    }
    final target = menu.forThisGame;
    if (target == null) _say(tr('No emulator for this game is installed.'), '');
    return target;
  }

  Future<void> _restore(RommSnapshot v) async {
    final target = await _targetFor(v);
    if (target == null || !mounted) return;
    final when = formatSaveTime(v.createdAt.toLocal());
    final ok = await showConfirm(
      context,
      title: tr('Put this version on this PC?'),
      body: tr('This replaces your {0} save with the version from {1}. Your current save is backed up first.', [
        target.emulatorId,
        when,
      ]),
      yes: tr('Put it on this PC'),
      focusYes: false,
    );
    if (!ok || !mounted) return;
    final reason = await ref.read(saveActionsProvider).restoreVersion(widget.game, v, target);
    _say(reason, tr('The save from {0} is on this PC now.', [when]));
  }

  Future<void> _pin(RommSnapshot v) async {
    final pinned = !v.isPinned;
    final reason = await ref.read(saveActionsProvider).pinVersion(v.id, pinned);
    if (reason == null && mounted) {
      setState(() {
        final i = _versions.indexWhere((x) => x.id == v.id);
        if (i >= 0) _versions[i] = v.withPinned(pinned);
      });
    }
    _say(
      reason == null ? null : tr('Couldn\'t change it: {0}', [reason]),
      pinned ? tr('Pinned: RomM keeps this version.') : tr('Not pinned any more.'),
    );
  }

  Future<void> _menu(RommSnapshot v) async {
    final put = v.save == null ? null : tr('Put on this PC');
    final pin = v.isPinned ? tr('Unpin') : tr('Pin');
    final labels = [?put, pin];
    final i = await showChoice(context, title: formatSaveTime(v.createdAt.toLocal()), labels: labels);
    if (i == null || !mounted) return;
    if (labels[i] == put) await _restore(v);
    if (labels[i] == pin) await _pin(v);
  }

  /// "from Steam Deck (Argosy) · RetroArch · 32 KB · held by 2 devices".
  static String versionLine(RommSnapshot v) => [
    if (v.deviceName case final d?) v.client == null ? tr('from {0}', [d]) : tr('from {0} ({1})', [d, v.client]),
    ?(v.save?.emulator ?? v.emulator),
    if (v.save case final s?) formatBytes(s.sizeBytes) else tr('states only'),
    if (v.heldBy.isNotEmpty)
      v.heldBy.length == 1 ? tr('on {0}', [v.heldBy.single]) : tr('on {0} devices', [v.heldBy.length]),
  ].join(' · ');

  @override
  Widget build(BuildContext context) {
    final current = widget.channel.current?.id;
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Backdrop(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const PageTopBar(scrolled: false),
            Expanded(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 900),
                  child: ListView(
                    key: const Key('page-SaveVersions'),
                    padding: const EdgeInsets.symmetric(horizontal: GSpace.s8, vertical: GSpace.s6),
                    children: [
                      Text(
                        widget.channel.label.isEmpty ? tr('Save history') : widget.channel.label,
                        style: const TextStyle(fontSize: GFont.xxxl, fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: GSpace.s1),
                      Text(
                        '${widget.game.displayName} · ${SaveHistoryScreen.channelLine(widget.channel)}',
                        style: const TextStyle(fontSize: GFont.lg, color: GColors.fgSecondary),
                      ),
                      const SizedBox(height: GSpace.s5),
                      for (final (i, v) in _versions.indexed)
                        HistoryRow(
                          key: ValueKey('version-${v.id}'),
                          autofocus: i == 0,
                          title: formatSaveTime(v.createdAt.toLocal()),
                          line: versionLine(v),
                          tags: [
                            if (v.id == current) SaveRow.tag(tr('newest'), GColors.success),
                            if (v.isPinned) SaveRow.tag(tr('pinned'), GColors.primary),
                          ],
                          onActivate: () => _menu(v),
                          onFavorite: () => _pin(v),
                        ),
                      if (_error != null)
                        Padding(
                          padding: const EdgeInsets.only(top: GSpace.s3),
                          child: Text(_error!, style: const TextStyle(color: GColors.danger)),
                        ),
                      if (_loading)
                        const Padding(
                          padding: EdgeInsets.all(GSpace.s4),
                          child: Center(child: CircularProgressIndicator()),
                        )
                      else if (_more || _error != null)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: GFocusable(
                            key: const ValueKey('versions-more'),
                            autofocus: _versions.isEmpty,
                            borderRadius: GRadius.pill,
                            onActivate: () {
                              if (_error != null) _more = true;
                              _load();
                            },
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: GSpace.s4, vertical: GSpace.s2),
                              child: Text(_error != null ? tr('Try again') : tr('Older versions')),
                            ),
                          ),
                        )
                      else if (_versions.isEmpty)
                        Text(
                          tr('This save history has no versions.'),
                          style: const TextStyle(fontSize: GFont.lg, color: GColors.fgMuted),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            HintBar(
              hints: [
                Hint(GameAction.confirm, tr('Put on this PC · Pin')),
                Hint(GameAction.favorite, tr('Pin · Unpin')),
                Hint(GameAction.back, tr('Back')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
