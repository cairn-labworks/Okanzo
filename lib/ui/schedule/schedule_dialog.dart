import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../components/form_components.dart' show canvasBoxBorderColor;
import '../theme/app_material.dart';

/// Opens a [ScheduleDialog].
Future<T?> showScheduleDialog<T>(BuildContext context, Widget dialog) =>
    showDialog<T>(
      context: context,
      barrierColor: appDialogBarrierColor(context),
      builder: (_) => dialog,
    );

/// The frame of a small dialog about a schedule.
class ScheduleDialog extends StatelessWidget {
  const ScheduleDialog({
    this.eyebrow,
    required this.title,
    required this.children,
    this.lesserAction,
    required this.actions,
    super.key,
  });

  final String? eyebrow;
  final String title;
  final List<Widget> children;

  /// An action that belongs apart from the others.
  final Widget? lesserAction;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    return BackdropFilter(
      filter: ImageFilter.blur(sigmaX: 3, sigmaY: 3),
      child: AlertDialog(
        scrollable: true,
        backgroundColor: appDialogBackgroundColor(context),
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        insetPadding: const EdgeInsets.all(20),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: BorderSide(color: canvasBoxBorderColor(colors)),
        ),
        titlePadding: const EdgeInsets.fromLTRB(24, 22, 24, 10),
        contentPadding: const EdgeInsets.symmetric(horizontal: 24),
        actionsPadding: const EdgeInsets.fromLTRB(24, 14, 24, 20),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            if (eyebrow case final String eyebrow) ...<Widget>[
              Text(
                eyebrow,
                style: theme.textTheme.labelSmall?.copyWith(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 1.35,
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 5),
            ],
            Text(
              title,
              style: theme.textTheme.headlineSmall?.copyWith(
                fontSize: 22,
                fontWeight: FontWeight.w500,
                letterSpacing: -0.6,
                height: 1.25,
                color: colors.onSurface,
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: 375,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          ),
        ),
        actionsAlignment: lesserAction == null
            ? MainAxisAlignment.end
            : MainAxisAlignment.spaceBetween,
        actions: <Widget>[
          ?lesserAction,
          OverflowBar(
            spacing: 8,
            overflowAlignment: OverflowBarAlignment.end,
            children: actions,
          ),
        ],
      ),
    );
  }
}
