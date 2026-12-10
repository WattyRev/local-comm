import 'package:flutter_webrtc/flutter_webrtc.dart';

import 'lan_candidates.dart';

class VoiceMesh {
  VoiceMesh({required this.selfId, required this.sendSignal, this.onChanged});

  final String selfId;
  final void Function(String remoteId, Map<String, dynamic> payload) sendSignal;
  final void Function()? onChanged;

  final Map<String, _PeerLink> _links = {};
  final Map<String, Future<void>> _opening = {};
  MediaStream? _local;
  bool _muted = false;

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
    await WebRTC.initialize();
    _local = await navigator.mediaDevices.getUserMedia({
      'audio': {
        'echoCancellation': true,
        'noiseSuppression': true,
        'autoGainControl': true,
        'channelCount': 1,
      },
      'video': false,
    });
    await Helper.setSpeakerphoneOn(true);
    _applyMute();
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
    pc.onConnectionState = (_) => onChanged?.call();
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
    _applyMute();
  }

  void _applyMute() {
    final local = _local;
    if (local == null) {
      return;
    }
    for (final track in local.getAudioTracks()) {
      track.enabled = !_muted;
    }
  }

  Future<void> setSpeakerphone(bool enabled) {
    return Helper.setSpeakerphoneOn(enabled);
  }

  Future<void> removePeer(String remoteId) async {
    _opening.remove(remoteId);
    final link = _links.remove(remoteId);
    await link?.pc.close();
    await link?.pc.dispose();
    onChanged?.call();
  }

  Future<void> close() async {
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
  bool remoteSet = false;
}
