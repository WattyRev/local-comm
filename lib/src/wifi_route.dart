import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

enum WifiRouteResult {
  /// This app's traffic now goes over the host's Wi-Fi.
  bound,

  /// Android would not allow it, which normally means a VPN is on.
  refused,

  /// The host is not on a Wi-Fi network this phone has joined.
  unavailable,
}

/// Keeps this app's traffic on the host's Wi-Fi.
///
/// A phone's hotspot often has no internet. Android then sends app traffic over
/// mobile data, even for addresses that only exist on the hotspot.
class WifiRoute {
  static const _channel = MethodChannel('local_comm/hotspot');

  static Future<WifiRouteResult> use(String host) async {
    if (!Platform.isAndroid ||
        InternetAddress.tryParse(host)?.type != InternetAddressType.IPv4) {
      return WifiRouteResult.unavailable;
    }
    try {
      final result = await _channel.invokeMethod<String>('useWifi', host);
      return switch (result) {
        'bound' => WifiRouteResult.bound,
        'refused' => WifiRouteResult.refused,
        _ => WifiRouteResult.unavailable,
      };
    } on PlatformException catch (error) {
      debugPrint('Could not use the Wi-Fi route: $error');
      return WifiRouteResult.unavailable;
    }
  }

  static Future<void> release() async {
    if (Platform.isAndroid) {
      await _channel.invokeMethod<void>('releaseWifi');
    }
  }
}
