import 'dart:io';

/// Rewrites WebRTC host candidates so phones exchange private LAN addresses.
///
/// Recent WebRTC builds hide the local IP behind an mDNS name (`*.local`).
/// That name only resolves when multicast works between the two phones. A
/// hotspot often forwards unicast and drops that multicast, so the address is
/// replaced with this device's private IPv4 before the candidate is sent.
/// Server-reflexive and relay candidates are dropped: there is no STUN server.
class LanCandidates {
  static bool isPrivateIpv4(String address) {
    final parts = address.split('.');
    if (parts.length != 4) {
      return false;
    }
    final numbers = <int>[];
    for (final part in parts) {
      final value = int.tryParse(part);
      if (value == null || value < 0 || value > 255) {
        return false;
      }
      numbers.add(value);
    }
    final first = numbers[0];
    final second = numbers[1];
    if (first == 10) {
      return true;
    }
    if (first == 192 && second == 168) {
      return true;
    }
    if (first == 172 && second >= 16 && second <= 31) {
      return true;
    }
    return false;
  }

  static Future<List<String>> localPrivateIpv4() async {
    final addresses = <String>[];
    final interfaces = await NetworkInterface.list(
      includeLinkLocal: false,
      type: InternetAddressType.IPv4,
    );
    for (final interface in interfaces) {
      for (final address in interface.addresses) {
        if (isPrivateIpv4(address.address) &&
            !addresses.contains(address.address)) {
          addresses.add(address.address);
        }
      }
    }
    return addresses;
  }

  /// Returns the candidate lines to send, without the `a=` prefix.
  /// An empty list means the candidate must not be sent.
  static List<String> rewriteCandidate(
    String candidate,
    List<String> localIpv4,
  ) {
    final parts = candidate.trim().split(RegExp(r'\s+'));
    final typIndex = parts.indexOf('typ');
    if (typIndex < 2 || typIndex + 1 >= parts.length) {
      return const [];
    }
    if (parts[typIndex + 1] != 'host') {
      return const [];
    }
    final address = parts[typIndex - 2];
    if (isPrivateIpv4(address)) {
      return [parts.join(' ')];
    }
    if (!address.endsWith('.local') || localIpv4.isEmpty) {
      return const [];
    }
    return [
      for (final ip in localIpv4)
        (List<String>.from(parts)..[typIndex - 2] = ip).join(' '),
    ];
  }

  static String rewriteSdp(String sdp, List<String> localIpv4) {
    final lines = sdp.split('\n');
    final rewritten = <String>[];
    for (final raw in lines) {
      final line = raw.replaceAll('\r', '');
      if (line.isEmpty) {
        continue;
      }
      if (!line.startsWith('a=candidate:')) {
        rewritten.add(line);
        continue;
      }
      final candidates = rewriteCandidate(line.substring(2), localIpv4);
      for (final candidate in candidates) {
        rewritten.add('a=$candidate');
      }
    }
    return '${rewritten.join('\r\n')}\r\n';
  }
}
