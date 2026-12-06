import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';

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
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: colors.primaryContainer,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(
                  Icons.explore_outlined,
                  size: 22,
                  color: colors.primary,
                ),
              ),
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
                'Track your net worth privately on your device, with no accounts or cloud. Take a quick tour of the key features?'
                    .tr(context),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 16),
              const _WelcomePoint(
                icon: Icons.trending_up,
                label: 'Multi-currency net worth & live quotes',
              ),
              const SizedBox(height: 8),
              const _WelcomePoint(
                icon: Icons.pie_chart_outline,
                label: 'Allocation charts & multiple portfolios',
              ),
              const SizedBox(height: 8),
              const _WelcomePoint(
                icon: Icons.lock_outline,
                label: 'One-tap Hide balances & encrypted backups',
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

class _WelcomePoint extends StatelessWidget {
  const _WelcomePoint({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colors.outlineVariant, width: 0.5),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: <Widget>[
            Icon(icon, size: 18, color: colors.primary),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                label.tr(context),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurface,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
