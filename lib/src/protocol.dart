class Protocol {
  static const join = 'join';
  static const joined = 'joined';
  static const error = 'error';
  static const peerJoined = 'peer-joined';
  static const peerLeft = 'peer-left';
  static const mute = 'mute';
  static const peerMuted = 'peer-muted';
  static const speakPermission = 'speak-permission';

  /// Sent by a phone that wants to start or stop sharing music.
  static const shareMusic = 'share-music';

  /// Tells everyone who is sharing music. The id is null when nobody is.
  static const musicSharer = 'music-sharer';
  static const musicDenied = 'music-denied';
  static const signal = 'signal';
  static const leave = 'leave';

  /// Sent to everyone in the room when the host turns the room code on or
  /// off. The `code` field is the new code, or null for an open room.
  static const roomCode = 'room-code';

  static const badCode = 'bad-code';
  static const badName = 'bad-name';

  static const serviceType = '_localcomm._tcp';
}
