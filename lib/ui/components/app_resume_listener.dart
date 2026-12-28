import 'package:flutter/widgets.dart';

/// Tells a screen when the app returns to the foreground.
mixin AppResumeListener<T extends StatefulWidget> on State<T> {
  late final AppLifecycleListener _listener;

  void onAppResumed();

  @override
  void initState() {
    super.initState();
    _listener = AppLifecycleListener(onResume: onAppResumed);
  }

  @override
  void dispose() {
    _listener.dispose();
    super.dispose();
  }
}
