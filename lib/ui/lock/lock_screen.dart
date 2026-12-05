import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../components/okanzo_brand.dart';

/// Full-screen gate shown while the app is locked.
class LockScreen extends StatelessWidget {
  const LockScreen({required this.onUnlock, this.error, super.key});

  final Future<void> Function() onUnlock;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                const OkanzoVaultMark(),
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
                if (error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 16),
                    child: Text(
                      error!.tr(context),
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.error,
                      ),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.only(top: 32),
                  child: FilledButton.icon(
                    onPressed: onUnlock,
                    icon: const Icon(Icons.fingerprint, size: 20),
                    label: Text('Unlock'.tr(context)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
