import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import 'okanzo_brand.dart';

enum GuidedTourWelcomeChoice { startTour, notNow }

Future<GuidedTourWelcomeChoice?> showGuidedTourWelcomeDialog(
  BuildContext context,
) {
  return showDialog<GuidedTourWelcomeChoice>(
    context: context,
    builder: (BuildContext dialogContext) => const GuidedTourWelcomeDialog(),
  );
}

/// One-time welcome invitation offered on a brand-new installation.
class GuidedTourWelcomeDialog extends StatelessWidget {
  const GuidedTourWelcomeDialog({super.key});

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    return AlertDialog(
      title: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              const OkanzoMark(size: 42),
              const SizedBox(width: 10),
              Flexible(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: colors.secondaryContainer,
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Text(
                    '1 min · Sample data'.tr(context),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.onSecondaryContainer,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text('Welcome to Okanzo'.tr(context)),
        ],
      ),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                'A quick look around, with sample data. Nothing you do here changes your portfolios.'
                    .tr(context),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 14),
              Text(
                'You can exit anytime or replay it later in Settings.'.tr(
                  context,
                ),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () =>
              Navigator.of(context).pop(GuidedTourWelcomeChoice.notNow),
          child: Text('Not now'.tr(context)),
        ),
        FilledButton(
          onPressed: () =>
              Navigator.of(context).pop(GuidedTourWelcomeChoice.startTour),
          child: Text('Start tour'.tr(context)),
        ),
      ],
    );
  }
}
