import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

enum MusicSource { app, files }

class MusicApp {
  const MusicApp({required this.package, required this.label});

  final String package;
  final String label;
}

class MusicFile {
  const MusicFile({required this.uri, required this.name});

  final String uri;
  final String name;
}

/// The music this phone is sharing, and the native mixer that sends it.
class MusicShare extends ChangeNotifier {
  MusicShare() {
    _channel.setMethodCallHandler(_onEvent);
  }

  static const _channel = MethodChannel('local_comm/music');
  static const maxDelayMs = 400;

  /// Called when the music stops by itself, such as after the last file.
  VoidCallback? onEnded;

  MusicSource? source;

  /// The app being shared. Null while sharing files or audio from any app.
  MusicApp? app;
  List<MusicFile> files = const [];
  int fileIndex = 0;
  bool playing = false;
  double musicLevel = 0.5;
  double micLevel = 1;
  String? notice;

  /// Whether this phone plays the music late enough to match the room.
  bool matchRoom = false;
  int delayMs = 120;

  bool get active => source != null;

  Future<bool> canCapture() async =>
      await _channel.invokeMethod<bool>('canCapture') ?? false;

  Future<List<MusicApp>> listApps() async {
    final raw = await _channel.invokeListMethod<Map<dynamic, dynamic>>(
      'listApps',
    );
    return [
      for (final entry in raw ?? const <Map<dynamic, dynamic>>[])
        MusicApp(package: '${entry['package']}', label: '${entry['label']}'),
    ];
  }

  Future<List<MusicFile>> pickFiles() async {
    final raw = await _channel.invokeListMethod<Map<dynamic, dynamic>>(
      'pickFiles',
    );
    return [
      for (final entry in raw ?? const <Map<dynamic, dynamic>>[])
        MusicFile(uri: '${entry['uri']}', name: '${entry['name']}'),
    ];
  }

  /// Returns false if the person declines the system prompt.
  Future<bool> startApp(MusicApp? target) async {
    await _sendLevels();
    final started =
        await _channel.invokeMethod<bool>('startCapture', {
          'package': target?.package,
        }) ??
        false;
    if (started) {
      _begin(MusicSource.app);
      app = target;
      matchRoom = false;
      notifyListeners();
    }
    return started;
  }

  Future<bool> startFiles(List<MusicFile> chosen) async {
    if (chosen.isEmpty) {
      return false;
    }
    await _sendLevels();
    _begin(MusicSource.files);
    files = List.unmodifiable(chosen);
    // Files make no sound here on their own, so always play the copy.
    matchRoom = true;
    await _channel.invokeMethod<void>('startFiles', {
      'uris': [for (final file in chosen) file.uri],
    });
    await _sendMonitor();
    notifyListeners();
    return true;
  }

  void _begin(MusicSource next) {
    source = next;
    app = null;
    files = const [];
    fileIndex = 0;
    playing = true;
    notice = null;
  }

  Future<void> setPlaying(bool value) =>
      _channel.invokeMethod<void>('setPaused', {'paused': !value});

  Future<void> skip(int offset) async {
    final next = fileIndex + offset;
    if (next >= 0 && next < files.length) {
      await _channel.invokeMethod<void>('skipTo', {'index': next});
    }
  }

  Future<void> setLevels({double? music, double? mic}) {
    musicLevel = music ?? musicLevel;
    micLevel = mic ?? micLevel;
    notifyListeners();
    return _sendLevels();
  }

  Future<void> setMatchRoom(bool value) {
    matchRoom = value;
    notifyListeners();
    return _sendMonitor();
  }

  Future<void> setDelay(int milliseconds) {
    delayMs = milliseconds.clamp(20, maxDelayMs);
    notifyListeners();
    return _sendMonitor();
  }

  /// Mutes the microphone inside the mixer, leaving the music playing.
  Future<void> setMicMuted(bool muted) async {
    final attached = await _channel.invokeMethod<bool>('setMicMuted', {
      'muted': muted,
    });
    if (attached != true) {
      throw StateError('Music sharing is not ready. Try again.');
    }
  }

  Future<void> stop() async {
    source = null;
    app = null;
    files = const [];
    playing = false;
    matchRoom = false;
    notice = null;
    notifyListeners();
    await _channel.invokeMethod<void>('release');
  }

  // Loudness is heard on a curve, so square the slider to make it feel even.
  Future<void> _sendLevels() => _channel.invokeMethod<void>('setLevels', {
    'mic': micLevel * micLevel,
    'music': musicLevel * musicLevel,
  });

  Future<void> _sendMonitor() => _channel.invokeMethod<void>('setMonitor', {
    'delayMs': matchRoom ? delayMs : null,
  });

  Future<void> _onEvent(MethodCall call) async {
    if (!active) {
      return;
    }
    final arguments = call.arguments;
    switch (call.method) {
      case 'ended':
        onEnded?.call();
      case 'silent':
        notice = arguments == true
            ? 'This app may not allow sharing. Try audio files.'
            : null;
        notifyListeners();
      case 'unreadable':
        if (arguments is int && arguments < files.length) {
          notice = 'Could not play ${files[arguments].name}.';
          notifyListeners();
        }
      case 'fileState':
        if (arguments is! Map || source != MusicSource.files) {
          return;
        }
        final index = arguments['index'];
        if (index is! int || index < 0) {
          onEnded?.call();
          return;
        }
        fileIndex = index;
        playing = arguments['playing'] == true;
        notifyListeners();
    }
  }
}
