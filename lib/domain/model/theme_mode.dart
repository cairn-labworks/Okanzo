/// User preference for the app's appearance.
enum AppThemeMode {
  system('SYSTEM', 'System default'),
  light('LIGHT', 'Light'),
  dark('DARK', 'Dark'),
  oledDark('OLED_DARK', 'OLED Dark');

  const AppThemeMode(this.storageName, this.displayName);

  final String storageName;
  final String displayName;

  static AppThemeMode fromName(String? name) {
    for (final mode in values) {
      if (mode.storageName == name) return mode;
    }
    return AppThemeMode.system;
  }
}
