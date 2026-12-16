import 'package:flutter/material.dart';

import '../../domain/model/release_notes.dart';
import '../../l10n/app_localizations.dart';
import '../theme/motion.dart';
import 'okanzo_brand.dart';
import 'type_icons.dart';

Future<void> showWhatsNewDialog(
  BuildContext context, {
  ReleaseNotes? releaseNotes,
  VoidCallback? onTakeTour,
}) {
  final ReleaseNotes notes = releaseNotes ?? AppReleaseNotes.current;
  return showDialog<void>(
    context: context,
    builder: (BuildContext dialogContext) =>
        WhatsNewDialog(releaseNotes: notes, onTakeTour: onTakeTour),
  );
}

class WhatsNewDialog extends StatelessWidget {
  const WhatsNewDialog({
    required this.releaseNotes,
    this.onTakeTour,
    super.key,
  });

  final ReleaseNotes releaseNotes;
  final VoidCallback? onTakeTour;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return MotionDialogEntrance(
      child: AlertDialog(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Row(
              children: <Widget>[
                const OkanzoMark(
                  key: ValueKey<String>('whats-new-brand-mark'),
                  size: 24,
                ),
                const SizedBox(width: 9),
                Flexible(
                  child: Text(
                    '${'Okanzo'.tr(context)} · v${releaseNotes.version}',
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.6,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              "What's new in {version}"
                  .tr(context)
                  .replaceAll('{version}', releaseNotes.version),
            ),
          ],
        ),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                for (
                  int i = 0;
                  i < releaseNotes.highlights.length;
                  i++
                ) ...<Widget>[
                  if (i > 0) const SizedBox(height: 12),
                  MotionStaggerItem(
                    index: i,
                    child: _HighlightTile(
                      highlight: releaseNotes.highlights[i],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: <Widget>[
          if (onTakeTour != null)
            TextButton(
              onPressed: () {
                Navigator.of(context).pop();
                onTakeTour!();
              },
              child: Text('Take tour'.tr(context)),
            ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text('Got it'.tr(context)),
          ),
        ],
      ),
    );
  }
}

class _HighlightTile extends StatelessWidget {
  const _HighlightTile({required this.highlight});

  final ReleaseHighlight highlight;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(
            releaseHighlightIcon(highlight.icon),
            size: 18,
            color: theme.colorScheme.primary,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                highlight.title.tr(context),
                style: theme.textTheme.titleSmall?.copyWith(
                  color: theme.colorScheme.onSurface,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                highlight.description.tr(context),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
