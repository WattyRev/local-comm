import 'package:flutter_test/flutter_test.dart';
import 'package:local_comm/src/lan_candidates.dart';

void main() {
  const local = ['192.168.4.20', '10.0.0.1'];

  test('keeps private host candidates and drops the rest', () {
    expect(
      LanCandidates.rewriteCandidate(
        'candidate:1 1 udp 1 192.168.1.8 50000 typ host generation 0',
        local,
      ),
      ['candidate:1 1 udp 1 192.168.1.8 50000 typ host generation 0'],
    );
    expect(
      LanCandidates.rewriteCandidate(
        'candidate:1 1 udp 1 8.8.8.8 50000 typ host',
        local,
      ),
      isEmpty,
    );
    expect(
      LanCandidates.rewriteCandidate(
        'candidate:1 1 udp 1 192.168.1.8 50000 typ srflx raddr 0.0.0.0 rport 0',
        local,
      ),
      isEmpty,
    );
  });

  test('replaces an mDNS host with each private IPv4', () {
    final rewritten = LanCandidates.rewriteCandidate(
      'candidate:1 1 udp 1 abcd.local 50000 typ host generation 0',
      local,
    );
    expect(rewritten, [
      'candidate:1 1 udp 1 192.168.4.20 50000 typ host generation 0',
      'candidate:1 1 udp 1 10.0.0.1 50000 typ host generation 0',
    ]);
  });

  test('rewrites candidate lines inside an SDP', () {
    final sdp = LanCandidates.rewriteSdp(
      'v=0\r\n'
      'a=candidate:1 1 udp 1 abcd.local 9 typ host\r\n'
      'a=candidate:2 1 udp 1 1.2.3.4 9 typ srflx\r\n',
      const ['10.1.1.1'],
    );
    expect(sdp, contains('a=candidate:1 1 udp 1 10.1.1.1 9 typ host'));
    expect(sdp, isNot(contains('srflx')));
    expect(sdp, isNot(contains('.local')));
    expect(sdp, isNot(contains('\r\n\r\n')));
    expect(sdp, endsWith('\r\n'));
  });

  test('recognizes private IPv4 ranges', () {
    expect(LanCandidates.isPrivateIpv4('10.0.0.1'), isTrue);
    expect(LanCandidates.isPrivateIpv4('172.16.0.1'), isTrue);
    expect(LanCandidates.isPrivateIpv4('172.31.255.255'), isTrue);
    expect(LanCandidates.isPrivateIpv4('172.32.0.1'), isFalse);
    expect(LanCandidates.isPrivateIpv4('192.168.0.1'), isTrue);
    expect(LanCandidates.isPrivateIpv4('8.8.8.8'), isFalse);
    expect(LanCandidates.isPrivateIpv4('not-an-ip'), isFalse);
  });
}
