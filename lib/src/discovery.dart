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

  Future<void> start() async {
    final discovery = BonsoirDiscovery(type: Protocol.serviceType);
    _discovery = discovery;
    await discovery.initialize();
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

  Future<void> stop() async {
    await _subscription?.cancel();
    _subscription = null;
    await _discovery?.stop();
    _discovery = null;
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
