import 'dart:async';

import 'package:bonsoir/bonsoir.dart';
import 'package:flutter/foundation.dart';

import 'lan_candidates.dart';
import 'protocol.dart';

class DiscoveredRoom {
  const DiscoveredRoom({
    required this.name,
    required this.host,
    required this.port,
    this.requiresCode = true,
  });

  final String name;
  final String host;
  final int port;

  /// False when the host has turned the room code off, so anyone on the
  /// network can join. Rooms from older builds do not say, and are treated
  /// as requiring a code.
  final bool requiresCode;
}

class RoomBrowser extends ChangeNotifier {
  BonsoirDiscovery? _discovery;
  StreamSubscription<BonsoirDiscoveryEvent>? _subscription;
  final Map<String, DiscoveredRoom> _rooms = {};

  List<DiscoveredRoom> get rooms => _rooms.values.toList();

  /// Starts a fresh search, replacing any search already running.
  Future<void> start() async {
    final stopped = stop();
    final discovery = BonsoirDiscovery(type: Protocol.serviceType);
    _discovery = discovery;
    await stopped;
    if (!identical(_discovery, discovery)) {
      return;
    }
    await discovery.initialize();
    // Stopped or restarted while this search was still being set up.
    if (!identical(_discovery, discovery)) {
      return;
    }
    _subscription = discovery.eventStream?.listen((event) async {
      switch (event) {
        case BonsoirDiscoveryServiceFoundEvent():
          await discovery.serviceResolver.resolveService(event.service);
        case BonsoirDiscoveryServiceResolvedEvent():
          _remember(event.service);
        case BonsoirDiscoveryServiceUpdatedEvent():
          _remember(event.service);
        case BonsoirDiscoveryServiceLostEvent():
          if (_rooms.remove(event.service.name) != null) {
            notifyListeners();
          }
        default:
          break;
      }
    });
    await discovery.start();
  }

  void _remember(BonsoirService service) {
    final host = _reachableHost(service.hostAddresses);
    if (host == null) {
      return;
    }
    _rooms[service.name] = DiscoveredRoom(
      name: service.name,
      host: host,
      port: service.port,
      requiresCode: service.attributes['code'] != '0',
    );
    notifyListeners();
  }

  String? _reachableHost(List<String> addresses) {
    for (final address in addresses) {
      if (LanCandidates.isPrivateIpv4(address)) {
        return address;
      }
    }
    for (final address in addresses) {
      if (!address.contains(':') && address != '127.0.0.1') {
        return address;
      }
    }
    return null;
  }

  /// Stops searching and forgets the rooms found, since nothing will report
  /// when they close.
  Future<void> stop() async {
    final subscription = _subscription;
    final discovery = _discovery;
    _subscription = null;
    _discovery = null;
    if (_rooms.isNotEmpty) {
      _rooms.clear();
      notifyListeners();
    }
    await subscription?.cancel();
    try {
      await discovery?.stop();
    } catch (_) {
      // The search never got going, so there is nothing to stop.
    }
  }
}

Future<BonsoirBroadcast> advertiseRoom({
  required String name,
  required int port,
  bool requiresCode = true,
}) async {
  final broadcast = BonsoirBroadcast(
    service: BonsoirService(
      name: name,
      type: Protocol.serviceType,
      port: port,
      attributes: {'code': requiresCode ? '1' : '0'},
    ),
  );
  await broadcast.initialize();
  await broadcast.start();
  return broadcast;
}
