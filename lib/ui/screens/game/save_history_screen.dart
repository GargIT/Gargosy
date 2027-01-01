import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/input/gamepad_service.dart';
import '../../../core/romm/romm_models.dart';
import '../../../core/romm/save_history.dart';
import '../../../l10n/tr.dart';
import '../../../play/save_actions.dart';
import '../../../providers/library_providers.dart';
import '../../shell/backdrop.dart';
import '../../shell/page_top_bar.dart';
import '../../theme/tokens.dart';
import '../../widgets/controller_dialogs.dart';
import '../../widgets/error_retry.dart';
import '../../widgets/g_focusable.dart';
import '../../widgets/hint_bar.dart';
import '../../widgets/save_list/save_labels.dart';
import '../../widgets/toast.dart';
import 'save_versions_screen.dart';

/// #341: the game's save history on RomM 5.5, from the Saves tab: the
/// player's channels (one playthrough each), A opens one's versions, X
/// deletes one (RomM keeps its newest and pinned versions as backups).
class SaveHistoryScreen extends ConsumerWidget {
  const SaveHistoryScreen({super.key, required this.game});
  final Game game;

  static Future<void> open(BuildContext context, Game game) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => SaveHistoryScreen(game: game)));

  /// "12 versions · newest 2 h ago · from Steam Deck".
  static String channelLine(RommChannel c) => [
    c.snapshotCount == 1 ? tr('1 version') : tr('{0} versions', [c.snapshotCount]),
    if (c.current case final v?) tr('newest {0}', [formatSaveTime(v.createdAt.toLocal())]),
    if (c.current?.deviceName case final d?) tr('from {0}', [d]),
    if (c.isPublic) tr('shared'),
  ].join(' · ');

  Future<void> _delete(BuildContext context, WidgetRef ref, RommChannel c) async {
    final ok = await showConfirm(
      context,
      title: tr('Delete this save history?'),
      body: tr(
        'RomM deletes {0}, {1} versions, for every device. It keeps the newest and any pinned version as backups. This PC\'s save stays.',
        [c.label, c.snapshotCount],
      ),
      yes: tr('Delete'),
      no: tr('Keep'),
      focusYes: false,
      danger: true,
    );
    if (!ok || !context.mounted) return;
    final reason = await ref.read(saveActionsProvider).deleteHistory(game, c);
    if (context.mounted) {
      showToast(
        context,
        reason == null ? tr('Deleted on RomM.') : tr('Couldn\'t delete it: {0}', [reason]),
        error: reason != null,
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final history = ref.watch(saveHistoryProvider(game.id));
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
                  child: history.when(
                    loading: () => const Center(child: CircularProgressIndicator()),
                    error: (e, _) => ErrorRetry(
                      message: describeLoadError(e),
                      onRetry: () => ref.invalidate(saveHistoryProvider(game.id)),
                    ),
                    data: (h) => ListView(
                      key: const Key('page-SaveHistory'),
                      padding: const EdgeInsets.symmetric(horizontal: GSpace.s8, vertical: GSpace.s6),
                      children: [
                        Text(
                          tr('Save history'),
                          style: const TextStyle(fontSize: GFont.xxxl, fontWeight: FontWeight.w800),
                        ),
                        const SizedBox(height: GSpace.s1),
                        Text(
                          game.displayName,
                          style: const TextStyle(fontSize: GFont.lg, color: GColors.fgSecondary),
                        ),
                        const SizedBox(height: GSpace.s5),
                        if (h == null || h.own.isEmpty)
                          Text(
                            h == null
                                ? tr('RomM keeps no save history for this game here: that needs RomM 5.5 or newer.')
                                : tr('RomM has no save history of yours for this game yet.'),
                            style: const TextStyle(fontSize: GFont.lg, color: GColors.fgMuted),
                          )
                        else
                          for (final (i, c) in h.own.indexed)
                            HistoryRow(
                              key: ValueKey('channel-${c.id}'),
                              autofocus: i == 0,
                              title: c.label.isEmpty ? tr('Save history') : c.label,
                              line: channelLine(c),
                              onActivate: () => SaveVersionsScreen.open(context, game, c),
                              onDetail: () => _delete(context, ref, c),
                            ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            HintBar(
              hints: [
                Hint(GameAction.confirm, tr('Versions')),
                Hint(GameAction.detail, tr('Delete history')),
                Hint(GameAction.back, tr('Back')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// A row of the save history's pages: a title, a line, tags.
class HistoryRow extends StatelessWidget {
  const HistoryRow({
    super.key,
    required this.title,
    required this.line,
    this.tags = const [],
    this.autofocus = false,
    this.onActivate,
    this.onDetail,
    this.onFavorite,
  });

  final String title;
  final String line;
  final List<Widget> tags;
  final bool autofocus;
  final VoidCallback? onActivate;
  final VoidCallback? onDetail;
  final VoidCallback? onFavorite;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: GSpace.s2),
    child: GFocusable(
      autofocus: autofocus,
      onActivate: onActivate,
      onDetail: onDetail,
      onFavorite: onFavorite,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(GSpace.s3),
        decoration: BoxDecoration(
          color: GColors.card,
          borderRadius: BorderRadius.circular(GRadius.card),
          border: Border.all(color: GColors.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: GSpace.s2,
              runSpacing: GSpace.s1,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  title,
                  style: const TextStyle(fontSize: GFont.lg, fontWeight: FontWeight.w700),
                ),
                ...tags,
              ],
            ),
            const SizedBox(height: GSpace.s1),
            Text(
              line,
              style: const TextStyle(fontSize: GFont.sm, color: GColors.fgSecondary),
            ),
          ],
        ),
      ),
    ),
  );
}
