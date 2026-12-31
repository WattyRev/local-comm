# Patched packages

## flutter_webrtc 1.7.0

Copied from pub.dev without its example, tests and editor files. `pubspec.yaml` points to it with `dependency_overrides`.

The only code change is in `android/src/main/java/com/cloudwebrtc/webrtc/MethodCallHandlerImpl.java`: it sets `options.disableNetworkMonitor = true`, which the plugin does not expose.

With the monitor on, WebRTC skips interfaces that Android does not list as networks, including the phone's own hotspot. It also binds each socket to an Android network, which Android refuses while a VPN is active.

To upgrade, copy in the new version and make the same change. If the plugin adds an option for this, use that and delete the copy.
