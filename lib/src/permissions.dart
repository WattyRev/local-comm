import 'package:permission_handler/permission_handler.dart';

class AppPermissions {
  static Future<bool> ensureCall() async {
    final microphone = await Permission.microphone.request();
    return microphone.isGranted;
  }

  static Future<void> ensureHotspot() async {
    final nearby = await Permission.nearbyWifiDevices.request();
    if (!nearby.isGranted) {
      await Permission.locationWhenInUse.request();
    }
  }
}
