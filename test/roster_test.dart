import 'package:flutter_test/flutter_test.dart';
import 'package:local_comm/src/roster.dart';

void main() {
  test('rejects a bad code or a blank name, and lets people rejoin', () {
    final roster = RoomRoster();
    expect(
      roster
          .join(peerId: 'a', name: '   ', code: '1234', expectedCode: '1234')
          .failure,
      JoinFailure.badName,
    );
    expect(
      roster
          .join(peerId: 'a', name: 'Ada', code: '0000', expectedCode: '1234')
          .failure,
      JoinFailure.badCode,
    );

    for (var index = 0; index < 3; index++) {
      final outcome = roster.join(
        peerId: 'peer-$index',
        name: 'Person $index',
        code: '1234',
        expectedCode: '1234',
      );
      expect(outcome.joined, isTrue);
      expect(outcome.peersBefore, hasLength(index));
    }

    expect(roster.leave('peer-0')?.name, 'Person 0');
    expect(
      roster
          .join(
            peerId: 'extra',
            name: 'Extra',
            code: '1234',
            expectedCode: '1234',
          )
          .joined,
      isTrue,
    );
    expect(roster.length, 3);
  });

  test('an open room accepts any code, a coded room needs the right one', () {
    final roster = RoomRoster();
    expect(
      roster
          .join(peerId: 'a', name: 'Ada', code: '', expectedCode: null)
          .joined,
      isTrue,
    );
    expect(
      roster
          .join(peerId: 'b', name: 'Bob', code: '9999', expectedCode: null)
          .joined,
      isTrue,
    );
    expect(
      roster
          .join(peerId: 'c', name: 'Cy', code: '', expectedCode: '1234')
          .failure,
      JoinFailure.badCode,
    );
  });

  test('room codes are four digits', () {
    expect(isRoomCode('1234'), isTrue);
    expect(isRoomCode('123'), isFalse);
    expect(isRoomCode('12a4'), isFalse);
    expect(RegExp(r'^\d{4}$').hasMatch(newRoomCode()), isTrue);
    expect(
      normalizeName('  Ada Lovelace the rest of the name  '),
      'Ada Lovelace the rest of',
    );
  });

  group('speaking permission', () {
    late RoomRoster roster;

    void join(String id) =>
        roster.join(peerId: id, name: id, code: '1234', expectedCode: '1234');
    RoomPeer peer(String id) =>
        roster.peers.firstWhere((entry) => entry.id == id);

    setUp(() {
      roster = RoomRoster(hostId: 'host');
      ['host', 'a', 'b'].forEach(join);
    });

    test('revoking mutes, and restoring leaves the person muted', () {
      expect(roster.setCanSpeak('a', false), isTrue);
      expect(peer('a').canSpeak, isFalse);
      expect(peer('a').muted, isTrue);
      expect(peer('b').canSpeak, isTrue);
      expect(roster.setMuted('a', false), isFalse);
      expect(peer('a').muted, isTrue);

      expect(roster.setCanSpeak('a', true), isTrue);
      expect(peer('a').muted, isTrue);
      expect(roster.setMuted('a', false), isTrue);
      expect(peer('a').muted, isFalse);
    });

    test('an individual revocation survives rejoining', () {
      roster.setCanSpeak('a', false);
      roster.leave('a');
      join('a');
      expect(peer('a').canSpeak, isFalse);
      expect(peer('a').muted, isTrue);
    });

    test('the room setting skips the host and covers late joiners', () {
      roster.setMuted('host', false);
      expect(roster.setCanSpeak('host', false), isFalse);
      expect(roster.setEveryoneCanSpeak(false), ['a', 'b']);
      expect(peer('host').canSpeak, isTrue);
      expect(peer('host').muted, isFalse);
      join('late');
      expect(peer('late').canSpeak, isFalse);
      expect(peer('late').muted, isTrue);

      roster.setCanSpeak('a', true);
      expect(peer('a').canSpeak, isTrue);
      expect(roster.setEveryoneCanSpeak(true), ['b', 'late']);
      expect(peer('b').muted, isTrue);
    });
  });

  group('music sharing', () {
    late RoomRoster roster;

    setUp(() {
      roster = RoomRoster(hostId: 'host');
      for (final id in ['host', 'a', 'b']) {
        roster.join(peerId: id, name: id, code: '1234', expectedCode: '1234');
      }
    });

    test('allows one person at a time', () {
      expect(roster.startMusic('stranger'), isFalse);
      expect(roster.startMusic('a'), isTrue);
      expect(roster.startMusic('a'), isTrue);
      expect(roster.startMusic('b'), isFalse);
      expect(roster.stopMusic('b'), isFalse);
      expect(roster.musicSharer, 'a');
      expect(roster.stopMusic('a'), isTrue);
      expect(roster.startMusic('b'), isTrue);
    });

    test('ends when the person leaves or may no longer speak', () {
      roster.startMusic('a');
      roster.leave('a');
      expect(roster.musicSharer, isNull);

      roster.startMusic('b');
      roster.setCanSpeak('b', false);
      expect(roster.musicSharer, isNull);
      expect(roster.startMusic('b'), isFalse);

      roster.setCanSpeak('b', true);
      roster.startMusic('b');
      roster.setEveryoneCanSpeak(false);
      expect(roster.musicSharer, isNull);

      roster.startMusic('host');
      roster.setEveryoneCanSpeak(true);
      expect(roster.musicSharer, 'host');
    });
  });

  test('tracks mute state per peer and clears it on leave', () {
    final roster = RoomRoster();
    roster.join(peerId: 'a', name: 'Ada', code: '1234', expectedCode: '1234');
    expect(roster.peers.single.muted, isTrue);

    expect(roster.setMuted('missing', false), isFalse);
    expect(roster.setMuted('a', false), isTrue);
    expect(roster.peers.single.muted, isFalse);
    expect(roster.peers.single.toJson()['muted'], isFalse);

    final second = roster.join(
      peerId: 'b',
      name: 'Bob',
      code: '1234',
      expectedCode: '1234',
    );
    expect(second.peersBefore.single.muted, isFalse);

    expect(roster.leave('a')?.muted, isFalse);
    roster.join(peerId: 'a', name: 'Ada', code: '1234', expectedCode: '1234');
    expect(roster.peers.firstWhere((peer) => peer.id == 'a').muted, isTrue);
  });

  test('speaking revocation follows a browser client id across rejoins', () {
    final roster = RoomRoster(hostId: 'host');
    roster.join(
      peerId: 'w-first',
      name: 'Web',
      code: '',
      expectedCode: null,
      clientId: 'w-stable',
    );
    expect(roster.canSpeak('w-first'), isTrue);
    expect(roster.setCanSpeak('w-first', false), isTrue);
    expect(roster.canSpeak('w-first'), isFalse);
    expect(roster.setMuted('w-first', false), isFalse);

    roster.leave('w-first');
    // A fresh connection id with the same client id is still revoked.
    roster.join(
      peerId: 'w-second',
      name: 'Web',
      code: '',
      expectedCode: null,
      clientId: 'w-stable',
    );
    expect(roster.canSpeak('w-second'), isFalse);
    expect(
      roster.peers.firstWhere((peer) => peer.id == 'w-second').canSpeak,
      isFalse,
    );

    // Restoring by the current id restores the stable identity too.
    expect(roster.setCanSpeak('w-second', true), isTrue);
    roster.leave('w-second');
    roster.join(
      peerId: 'w-third',
      name: 'Web',
      code: '',
      expectedCode: null,
      clientId: 'w-stable',
    );
    expect(roster.canSpeak('w-third'), isTrue);
  });
}
