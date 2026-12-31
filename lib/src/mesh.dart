import 'dart:async';

import 'package:flutter_webrtc/flutter_webrtc.dart';

import 'lan_candidates.dart';

enum AudioOutput {
  speaker('Speaker'),
  earpiece('Earpiece'),
  headphones('Headphones'),
  bluetooth('Bluetooth');

  const AudioOutput(this.label);

  final String label;
}

class VoiceMesh {
  VoiceMesh({
    required this.selfId,
    required this.sendSignal,
    required this.setMixerMicMuted,
    this.onChanged,
  });

  /// Opus needs more room for music than for speech.
  static const int _musicBitrate = 96000;
  static const int _voiceBitrate = 32000;

  static const double _speakingThreshold = 0.02;
  static const Duration _speakingHold = Duration(milliseconds: 350);
  static const Duration _statsPollInterval = Duration(milliseconds: 150);

  final String selfId;
  final void Function(String remoteId, Map<String, dynamic> payload) sendSignal;

  /// Mutes only the microphone, before music is added to the same track.
  final Future<void> Function(bool muted) setMixerMicMuted;
  final void Function()? onChanged;

  final Map<String, _PeerLink> _links = {};
  final Map<String, Future<void>> _opening = {};
  MediaStream? _local;
  Timer? _statsTimer;
  bool _pollingStats = false;
  bool _muted = true;
  bool _sharingMusic = false;
  AudioOutput _audioOutput = AudioOutput.speaker;
  AudioOutput? _connectedHeadset;
  final Set<String> _silenced = {};

  AudioOutput get audioOutput => _audioOutput;
  AudioOutput? get connectedHeadset => _connectedHeadset;

  static AudioOutput? detectHeadset(Iterable<MediaDeviceInfo> devices) {
    var hasWired = false;
    for (final device in devices) {
      if (device.kind != 'audiooutput') {
        continue;
      }
      final info = '${device.deviceId} ${device.groupId ?? ''} ${device.label}'
          .toLowerCase();
      if (info.contains('bluetooth')) {
        return AudioOutput.bluetooth;
      }
      if (info.contains('wired-headset') ||
          info.contains('headphone') ||
          info.contains('headset') ||
          info.contains('usb')) {
        hasWired = true;
      }
    }
    return hasWired ? AudioOutput.headphones : null;
  }

  /// Stops playing [remoteId] here, whatever that phone keeps sending.
  void setPeerSilenced(String remoteId, bool silenced) {
    if (silenced) {
      _silenced.add(remoteId);
    } else {
      _silenced.remove(remoteId);
    }
    for (final track in _links[remoteId]?.remoteTracks ?? const []) {
      track.enabled = !silenced;
    }
  }

  bool isSpeaking(String remoteId) => _links[remoteId]?.speaking ?? false;

  String linkLabel(String remoteId) {
    final state = _links[remoteId]?.pc.connectionState;
    return switch (state) {
      RTCPeerConnectionState.RTCPeerConnectionStateConnected => 'Connected',
      RTCPeerConnectionState.RTCPeerConnectionStateFailed => 'Cannot reach',
      RTCPeerConnectionState.RTCPeerConnectionStateDisconnected =>
        'Reconnecting',
      RTCPeerConnectionState.RTCPeerConnectionStateClosed => 'Left',
      _ => 'Connecting',
    };
  }

  Future<void> start() async {
    // Match the music mixer's rate so shared music is not reduced to call quality.
    await WebRTC.initialize(options: {'audioSampleRate': 48000});
    _local = await navigator.mediaDevices.getUserMedia({
      'audio': {
        'echoCancellation': true,
        'noiseSuppression': true,
        'autoGainControl': true,
        'channelCount': 1,
      },
      'video': false,
    });
    await Helper.setSpeakerphoneOnButPreferBluetooth();
    await _refreshAudioDevices(autoRoute: true);
    navigator.mediaDevices.ondevicechange = (_) {
      unawaited(_refreshAudioDevices(autoRoute: true));
    };
    _applyMute();
    _statsTimer?.cancel();
    _statsTimer = Timer.periodic(_statsPollInterval, (_) {
      unawaited(_pollAudioLevels());
    });
  }

  Future<void> _pollAudioLevels() async {
    if (_pollingStats || _links.isEmpty) {
      return;
    }
    _pollingStats = true;
    var changed = false;
    final now = DateTime.now();
    try {
      for (final entry in _links.entries.toList()) {
        final link = entry.value;
        if (_links[entry.key] != link) {
          continue;
        }
        final connected =
            link.pc.connectionState ==
            RTCPeerConnectionState.RTCPeerConnectionStateConnected;
        if (!connected) {
          if (link.speaking) {
            link.speaking = false;
            link.lastSpokeAt = null;
            changed = true;
          }
          continue;
        }
        try {
          final stats = await link.pc.getStats();
          var maxLevel = 0.0;
          for (final report in stats) {
            if (report.type != 'inbound-rtp') {
              continue;
            }
            final kind = report.values['kind'] ?? report.values['mediaType'];
            if (kind != 'audio') {
              continue;
            }
            final level = report.values['audioLevel'];
            if (level is num && level.toDouble() > maxLevel) {
              maxLevel = level.toDouble();
            }
          }
          if (maxLevel > _speakingThreshold) {
            link.lastSpokeAt = now;
          }
          final nextSpeaking =
              link.lastSpokeAt != null &&
              now.difference(link.lastSpokeAt!) <= _speakingHold;
          if (nextSpeaking != link.speaking) {
            link.speaking = nextSpeaking;
            changed = true;
          }
        } catch (_) {
          // Ignore transient stats errors while a peer is closing.
        }
      }
    } finally {
      _pollingStats = false;
    }
    if (changed) {
      onChanged?.call();
    }
  }

  Future<void> addPeer(String remoteId) {
    if (remoteId == selfId) {
      return Future<void>.value();
    }
    return _opening.putIfAbsent(remoteId, () async {
      try {
        await _open(remoteId);
      } catch (_) {
        _opening.remove(remoteId);
        final failed = _links.remove(remoteId);
        await failed?.pc.close();
        rethrow;
      }
    });
  }

  Future<void> _open(String remoteId) async {
    final local = _local;
    if (local == null) {
      throw StateError('Microphone is not started.');
    }
    final pc = await createPeerConnection({
      'iceServers': <dynamic>[],
      'sdpSemantics': 'unified-plan',
      'bundlePolicy': 'max-bundle',
      'rtcpMuxPolicy': 'require',
    });
    final link = _PeerLink(pc);
    _links[remoteId] = link;
    pc.onTrack = (event) {
      if (event.track.kind != 'audio') {
        return;
      }
      link.remoteTracks.add(event.track);
      event.track.enabled = !_silenced.contains(remoteId);
    };
    pc.onConnectionState = (state) {
      if (_sharingMusic &&
          state == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
        unawaited(_applyBitrate(link));
      }
      onChanged?.call();
    };
    pc.onIceConnectionState = (_) => onChanged?.call();
    pc.onIceCandidate = (candidate) async {
      final raw = candidate.candidate;
      if (raw == null || raw.isEmpty) {
        return;
      }
      final addresses = await LanCandidates.localPrivateIpv4();
      for (final line in LanCandidates.rewriteCandidate(raw, addresses)) {
        sendSignal(remoteId, {
          'kind': 'candidate',
          'candidate': line,
          'sdpMid': candidate.sdpMid,
          'sdpMLineIndex': candidate.sdpMLineIndex,
        });
      }
    };
    for (final track in local.getAudioTracks()) {
      await pc.addTrack(track, local);
    }
    onChanged?.call();
    if (selfId.compareTo(remoteId) < 0) {
      final offer = await pc.createOffer();
      await pc.setLocalDescription(offer);
      final addresses = await LanCandidates.localPrivateIpv4();
      sendSignal(remoteId, {
        'kind': 'offer',
        'sdp': LanCandidates.rewriteSdp(offer.sdp ?? '', addresses),
      });
    }
  }

  Future<void> handleSignal(
    String remoteId,
    Map<String, dynamic> payload,
  ) async {
    await addPeer(remoteId);
    final link = _links[remoteId];
    if (link == null) {
      return;
    }
    switch (payload['kind']) {
      case 'offer':
        if (selfId.compareTo(remoteId) < 0) {
          return;
        }
        await link.pc.setRemoteDescription(
          RTCSessionDescription('${payload['sdp'] ?? ''}', 'offer'),
        );
        link.remoteSet = true;
        await _flush(link);
        final answer = await link.pc.createAnswer();
        await link.pc.setLocalDescription(answer);
        final addresses = await LanCandidates.localPrivateIpv4();
        sendSignal(remoteId, {
          'kind': 'answer',
          'sdp': LanCandidates.rewriteSdp(answer.sdp ?? '', addresses),
        });
      case 'answer':
        if (link.remoteSet) {
          return;
        }
        await link.pc.setRemoteDescription(
          RTCSessionDescription('${payload['sdp'] ?? ''}', 'answer'),
        );
        link.remoteSet = true;
        await _flush(link);
      case 'candidate':
        final candidate = RTCIceCandidate(
          payload['candidate'] as String?,
          payload['sdpMid'] as String?,
          (payload['sdpMLineIndex'] as num?)?.toInt(),
        );
        if (link.remoteSet) {
          await link.pc.addCandidate(candidate);
        } else {
          link.pending.add(candidate);
        }
    }
  }

  Future<void> _flush(_PeerLink link) async {
    final queued = List<RTCIceCandidate>.of(link.pending);
    link.pending.clear();
    for (final candidate in queued) {
      await link.pc.addCandidate(candidate);
    }
  }

  Future<void> setMuted(bool muted) async {
    _muted = muted;
    if (_sharingMusic) {
      await setMixerMicMuted(muted);
    }
    _applyMute();
  }

  /// While music is shared the outgoing track stays on and the mixer handles
  /// the microphone mute. The order matters: a muted mic must never be sent.
  Future<void> setSharingMusic(bool sharing) async {
    if (sharing) {
      bool applied;
      do {
        applied = _muted;
        await setMixerMicMuted(applied);
      } while (applied != _muted);
    }
    _sharingMusic = sharing;
    _applyMute();
    await Future.wait(_links.values.toList().map(_applyBitrate));
  }

  Future<void> _applyBitrate(_PeerLink link) async {
    try {
      for (final sender in await link.pc.getSenders()) {
        final parameters = sender.parameters;
        final encodings = parameters.encodings;
        if (sender.track?.kind != 'audio' || encodings == null) {
          continue;
        }
        for (final encoding in encodings) {
          encoding.maxBitrate = _sharingMusic ? _musicBitrate : _voiceBitrate;
        }
        await sender.setParameters(parameters);
      }
    } catch (_) {
      // The peer may be closing. It is set again when a link connects.
    }
  }

  void _applyMute() {
    final local = _local;
    if (local == null) {
      return;
    }
    for (final track in local.getAudioTracks()) {
      track.enabled = _sharingMusic || !_muted;
    }
  }

  Future<void> _refreshAudioDevices({required bool autoRoute}) async {
    try {
      final devices = await navigator.mediaDevices.enumerateDevices();
      final headset = detectHeadset(devices);
      final headsetChanged = headset != _connectedHeadset;
      _connectedHeadset = headset;
      if (autoRoute && headsetChanged) {
        _audioOutput = headset ?? AudioOutput.speaker;
        await Helper.setSpeakerphoneOnButPreferBluetooth();
      } else if (headset != null && _audioOutput != AudioOutput.speaker) {
        _audioOutput = headset;
      }
      onChanged?.call();
    } catch (_) {
      // Device enumeration may be unavailable on some platforms; keep current route.
    }
  }

  Future<void> toggleAudioOutput() async {
    if (_connectedHeadset != null) {
      if (_audioOutput == AudioOutput.speaker) {
        _audioOutput = _connectedHeadset!;
        await Helper.setSpeakerphoneOnButPreferBluetooth();
      } else {
        _audioOutput = AudioOutput.speaker;
        await Helper.setSpeakerphoneOn(true);
      }
    } else {
      if (_audioOutput == AudioOutput.speaker) {
        _audioOutput = AudioOutput.earpiece;
        await Helper.setSpeakerphoneOn(false);
      } else {
        _audioOutput = AudioOutput.speaker;
        await Helper.setSpeakerphoneOn(true);
      }
    }
    onChanged?.call();
  }

  Future<void> setSpeakerphone(bool enabled) {
    _audioOutput = enabled ? AudioOutput.speaker : AudioOutput.earpiece;
    return Helper.setSpeakerphoneOn(enabled);
  }

  Future<void> removePeer(String remoteId) async {
    _opening.remove(remoteId);
    _silenced.remove(remoteId);
    final link = _links.remove(remoteId);
    await link?.pc.close();
    await link?.pc.dispose();
    onChanged?.call();
  }

  Future<void> close() async {
    navigator.mediaDevices.ondevicechange = null;
    _connectedHeadset = null;
    _audioOutput = AudioOutput.speaker;
    _statsTimer?.cancel();
    _statsTimer = null;
    final links = _links.values.toList();
    _links.clear();
    _opening.clear();
    for (final link in links) {
      await link.pc.close();
      await link.pc.dispose();
    }
    final local = _local;
    _local = null;
    if (local != null) {
      for (final track in local.getTracks()) {
        await track.stop();
      }
      await local.dispose();
    }
  }
}

class _PeerLink {
  _PeerLink(this.pc);

  final RTCPeerConnection pc;
  final List<RTCIceCandidate> pending = [];
  final List<MediaStreamTrack> remoteTracks = [];
  bool remoteSet = false;
  bool speaking = false;
  DateTime? lastSpokeAt;
}
