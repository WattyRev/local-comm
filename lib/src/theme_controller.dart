import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart' show ThemeMode;
import 'package:shared_preferences/shared_preferences.dart';

/// Holds the user's light/dark appearance preference.
///
/// Defaults to [ThemeMode.system], which follows the device setting.
/// The choice is persisted in [SharedPreferences] so it survives restarts.
class ThemeController extends ChangeNotifier {
  ThemeController({SharedPreferences? preferences})
    : _preferences = preferences,
      _themeMode = _parse(preferences?.getString(_key));

  static const String _key = 'theme_mode';

  final SharedPreferences? _preferences;
  ThemeMode _themeMode;

  ThemeMode get themeMode => _themeMode;

  /// Sets the theme mode, notifies listeners, and persists the choice.
  Future<void> setThemeMode(ThemeMode mode) async {
    if (mode == _themeMode) {
      // Still persist, in case this instance has no stored value yet.
      await _save(mode);
      return;
    }
    _themeMode = mode;
    notifyListeners();
    await _save(mode);
  }

  Future<void> _save(ThemeMode mode) async {
    final preferences = _preferences ?? await SharedPreferences.getInstance();
    await preferences.setString(_key, mode.name);
  }

  static ThemeMode _parse(String? value) => switch (value) {
    'light' => ThemeMode.light,
    'dark' => ThemeMode.dark,
    _ => ThemeMode.system,
  };
}
