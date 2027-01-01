import 'package:flutter/services.dart';

const _channel = MethodChannel('local_comm/app_info');

/// The version shown in the drawer footer.
///
/// Android resolves this from the install source: USB (`adb`) installs
/// report the short git commit the build came from, while on-device APK
/// installs report the release semver. Returns `null` off Android (or if
/// the native side is unavailable) so callers can hide the footer.
Future<String?> loadAppVersion() async {
  try {
    final version = await _channel.invokeMethod<String>('getAppVersion');
    return (version == null || version.isEmpty) ? null : version;
  } on MissingPluginException {
    return null;
  } on PlatformException {
    return null;
  }
}
