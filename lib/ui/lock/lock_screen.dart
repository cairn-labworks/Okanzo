import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../components/okanzo_brand.dart';
import '../theme/motion.dart';

/// Full-screen gate shown while the app is locked.
class LockScreen extends StatefulWidget {
  const LockScreen({
    required this.onUnlock,
    this.error,
    this.errorEpoch = 0,
    super.key,
  });

  final Future<void> Function() onUnlock;
  final String? error;
  final int errorEpoch;

  @override
  State<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends State<LockScreen> with TickerProviderStateMixin {
  late final AnimationController _entryController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 280),
  );
  late final Animation<double> _entryProgress = _entryController.drive(
    CurveTween(curve: emphasizedDecelerate),
  );
  late final AnimationController _errorShakeController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
    value: 1,
  );
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _entryController.value = 1;
      _errorShakeController.value = 1;
      _started = true;
    } else if (!_started) {
      _started = true;
      _entryController.forward();
    }
  }

  @override
  void didUpdateWidget(LockScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.error != null &&
        (widget.error != oldWidget.error ||
            widget.errorEpoch != oldWidget.errorEpoch) &&
        !MediaQuery.disableAnimationsOf(context)) {
      _errorShakeController.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _entryController.dispose();
    _errorShakeController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final bool reduced = MediaQuery.disableAnimationsOf(context);
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: AnimatedBuilder(
              animation: _entryProgress,
              builder: (BuildContext context, Widget? child) {
                final double t = reduced ? 1.0 : _entryProgress.value;
                return Opacity(
                  opacity: (0.4 + 0.6 * t).clamp(0.0, 1.0),
                  child: Transform.translate(
                    offset: Offset(0, 10 * (1 - t)),
                    child: child,
                  ),
                );
              },
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  AnimatedBuilder(
                    animation: _errorShakeController,
                    builder: (BuildContext context, Widget? child) {
                      final double t = _errorShakeController.value;
                      final double dx = (reduced || t >= 1)
                          ? 0
                          : math.sin(t * math.pi * 3) * 6 * (1 - t);
                      return Transform.translate(
                        offset: Offset(dx, 0),
                        child: child,
                      );
                    },
                    child: const OkanzoVaultMark(),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(top: 24),
                    child: Text(
                      'Okanzo is locked'.tr(context),
                      textAlign: TextAlign.center,
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      'Unlock with your fingerprint or device PIN to view your '
                              'net worth.'
                          .tr(context),
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  DisclosureSize(
                    child: widget.error != null
                        ? Padding(
                            padding: const EdgeInsets.only(top: 16),
                            child: Text(
                              widget.error!.tr(context),
                              textAlign: TextAlign.center,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: theme.colorScheme.error,
                              ),
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(top: 32),
                    child: FilledButton.icon(
                      onPressed: widget.onUnlock,
                      icon: const Icon(Icons.fingerprint, size: 20),
                      label: Text('Unlock'.tr(context)),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
