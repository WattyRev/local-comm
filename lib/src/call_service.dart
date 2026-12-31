import 'dart:io';

import 'package:flutter_foreground_task/flutter_foreground_task.dart';

class CallService {
  static bool _ready = false;

  static void ensureInit() {
    if (_ready) {
      return;
    }
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'local_comm_call',
        channelName: 'Voice room',
        channelDescription: 'Shown while a Local Comm room is open.',
        onlyAlertOnce: true,
      ),
      iosNotificationOptions: const IOSNotificationOptions(
        showNotification: false,
        playSound: false,
      ),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.nothing(),
        allowWakeLock: true,
        allowWifiLock: true,
        allowAutoRestart: false,
        // Leave stopWithTask unset: the plugin stops the service on every
        // activity pause when it is true, including when the screen locks.
        // android:stopWithTask in the manifest covers swiping the app away.
      ),
    );
    _ready = true;
  }

  static Future<bool> start() async {
    if (!Platform.isAndroid) {
      return true;
    }
    ensureInit();
    final notification =
        await FlutterForegroundTask.checkNotificationPermission();
    if (notification != NotificationPermission.granted) {
      await FlutterForegroundTask.requestNotificationPermission();
    }
    if (await FlutterForegroundTask.isRunningService) {
      return true;
    }
    final result = await FlutterForegroundTask.startService(
      serviceTypes: const [ForegroundServiceTypes.microphone],
      notificationTitle: 'Local Comm',
      notificationText: 'Voice room is open',
      callback: localCommForegroundCallback,
    );
    return result is ServiceRequestSuccess;
  }

  static Future<void> stop() async {
    if (!Platform.isAndroid) {
      return;
    }
    if (await FlutterForegroundTask.isRunningService) {
      await FlutterForegroundTask.stopService();
    }
  }
}

@pragma('vm:entry-point')
void localCommForegroundCallback() {
  FlutterForegroundTask.setTaskHandler(_KeepAliveTask());
}

class _KeepAliveTask extends TaskHandler {
  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {}

  @override
  void onRepeatEvent(DateTime timestamp) {}

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {}
}
