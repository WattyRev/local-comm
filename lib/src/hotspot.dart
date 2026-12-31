import 'package:flutter/services.dart';

class HotspotCredentials {
  const HotspotCredentials({this.ssid, this.password});

  final String? ssid;
  final String? password;

  bool get canShare =>
      ssid != null &&
      ssid!.isNotEmpty &&
      password != null &&
      password!.isNotEmpty;
}

class HotspotControl {
  static const _channel = MethodChannel('local_comm/hotspot');

  static Future<HotspotCredentials> start() async {
    final raw = await _channel.invokeMapMethod<String, dynamic>('start');
    return HotspotCredentials(
      ssid: raw?['ssid'] as String?,
      password: raw?['password'] as String?,
    );
  }

  static Future<void> stop() => _channel.invokeMethod<void>('stop');

  static Future<void> openSettings() =>
      _channel.invokeMethod<void>('openSettings');

  static Future<bool> hasWifiOrHotspot() async {
    final active = await _channel.invokeMethod<bool>('hasWifiOrHotspot');
    return active ?? false;
  }

  static String wifiQr(HotspotCredentials credentials) {
    String escape(String value) => value.replaceAllMapped(
      RegExp(r'[\\;,:" ]'),
      (match) => '\\${match[0]}',
    );
    return 'WIFI:T:WPA;S:${escape(credentials.ssid!)};P:${escape(credentials.password!)};;';
  }
}
