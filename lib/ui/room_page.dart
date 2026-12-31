import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../src/call_session.dart';
import '../src/hotspot.dart';
import 'music_panel.dart';

class RoomPage extends StatelessWidget {
  const RoomPage({super.key, required this.session});

  final CallSession session;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          _leave(context);
        }
      },
      child: ListenableBuilder(
        listenable: session,
        builder: (context, _) {
          final credentials = session.hotspot;
          return Scaffold(
            appBar: AppBar(
              title: Text(session.isHost ? 'Hosting' : 'In the room'),
              leading: IconButton(
                icon: const Icon(Icons.close),
                onPressed: () => _leave(context),
              ),
            ),
            body: ListView(
              padding: const EdgeInsets.all(24),
              children: [
                if (session.code != null)
                  Text(
                    session.code!,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.displayMedium,
                  ),
                const SizedBox(height: 8),
                Text(
                  session.people == 1 ? '1 person' : '${session.people} people',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleMedium,
                ),
                if (session.notice != null) ...[
                  const SizedBox(height: 12),
                  Text(session.notice!),
                ],
                if (session.isHost) ...[
                  const SizedBox(height: 24),
                  Text('Address', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 8),
                  if (session.addresses.isEmpty)
                    const Text('Waiting for a local address.')
                  else
                    for (final address in session.addresses)
                      Text('$address:${session.port}'),
                  const SizedBox(height: 16),
                  if (Platform.isAndroid)
                    FilledButton.tonal(
                      onPressed: session.hotspotRunning
                          ? null
                          : () async {
                              final failure = await session.startHotspot();
                              if (failure != null && context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text(failure)),
                                );
                              }
                            },
                      child: const Text('Start a hotspot'),
                    ),
                  if (session.hotspotRunning &&
                      credentials != null &&
                      credentials.canShare) ...[
                    const SizedBox(height: 16),
                    Text(
                      'Others scan this code to join the Wi-Fi, then open Bridle.',
                      style: theme.textTheme.bodyMedium,
                    ),
                    const SizedBox(height: 12),
                    Center(
                      child: QrImageView(
                        data: HotspotControl.wifiQr(credentials),
                        size: 180,
                        backgroundColor: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(credentials.ssid!),
                  ] else if (session.hotspotRunning) ...[
                    const SizedBox(height: 12),
                    const Text(
                      'Android hid the hotspot password. Open hotspot settings and read the password from there, then have the other phones join that Wi-Fi.',
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton(
                      onPressed: session.openHotspotSettings,
                      child: const Text('Open hotspot settings'),
                    ),
                  ],
                ],
                const SizedBox(height: 24),
                Text('People', style: theme.textTheme.titleMedium),
                const SizedBox(height: 8),
                if (session.isHost)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Allow everyone to speak'),
                    subtitle: const Text(
                      'Also applies to people who join later',
                    ),
                    value: session.everyoneCanSpeak,
                    onChanged: session.setEveryoneCanSpeak,
                  ),
                if (session.peers.isEmpty)
                  const Text('Waiting for someone else to join.')
                else
                  for (final peer in session.peers)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(peer.name),
                      subtitle: Text(
                        session.isHost && !peer.canSpeak
                            ? '${peer.link} · Muted by you'
                            : peer.link,
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (peer.sharingMusic)
                            Tooltip(
                              message: 'Sharing music',
                              child: Icon(
                                Icons.music_note,
                                size: 20,
                                color: theme.colorScheme.primary,
                                semanticLabel: 'Sharing music',
                              ),
                            ),
                          _PeerAudioIndicator(peer: peer),
                          if (session.isHost)
                            IconButton(
                              tooltip: peer.canSpeak
                                  ? 'Stop ${peer.name} from speaking'
                                  : 'Allow ${peer.name} to speak',
                              icon: Icon(
                                peer.canSpeak
                                    ? Icons.record_voice_over
                                    : Icons.voice_over_off,
                              ),
                              onPressed: () => session.setPeerCanSpeak(
                                peer.id,
                                !peer.canSpeak,
                              ),
                            ),
                        ],
                      ),
                    ),
                const SizedBox(height: 24),
                MusicPanel(session: session),
                const SizedBox(height: 24),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.tonal(
                        onPressed: session.canSpeak
                            ? () => session.setMuted(!session.muted)
                            : null,
                        child: Text(
                          !session.canSpeak
                              ? 'Muted by host'
                              : session.muted
                              ? 'Unmute'
                              : 'Mute',
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton.tonal(
                        onPressed: session.toggleAudioOutput,
                        child: Text(session.audioOutput.label),
                      ),
                    ),
                  ],
                ),
                if (!session.canSpeak) ...[
                  const SizedBox(height: 8),
                  Text(
                    'The host has muted you. You can unmute once they allow you to speak.',
                    style: theme.textTheme.bodyMedium,
                  ),
                ],
                const SizedBox(height: 12),
                OutlinedButton(
                  onPressed: () => _leave(context),
                  child: const Text('Leave'),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _leave(BuildContext context) async {
    await session.leave();
    if (context.mounted) {
      Navigator.of(context).pop();
    }
  }
}

class _PeerAudioIndicator extends StatelessWidget {
  const _PeerAudioIndicator({required this.peer});

  final PeerStatus peer;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    if (peer.muted) {
      return Tooltip(
        message: 'Muted',
        child: Icon(
          Icons.mic_off,
          size: 20,
          color: colors.onSurfaceVariant,
          semanticLabel: 'Muted',
        ),
      );
    }
    if (peer.speaking) {
      return Tooltip(
        message: 'Speaking',
        child: _SpeakingIndicator(color: colors.primary),
      );
    }
    return const SizedBox.shrink();
  }
}

class _SpeakingIndicator extends StatefulWidget {
  const _SpeakingIndicator({required this.color});

  final Color color;

  @override
  State<_SpeakingIndicator> createState() => _SpeakingIndicatorState();
}

class _SpeakingIndicatorState extends State<_SpeakingIndicator>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const barCount = 3;
    const maxHeight = 18.0;
    const minHeight = 5.0;
    return Semantics(
      label: 'Speaking',
      child: SizedBox(
        width: 20,
        height: maxHeight,
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) {
            final t = _controller.value * 2 * math.pi;
            return Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                for (var i = 0; i < barCount; i++)
                  Container(
                    width: 3,
                    height:
                        minHeight +
                        (maxHeight - minHeight) *
                            (0.5 + 0.5 * math.sin(t + i * 1.4)),
                    decoration: BoxDecoration(
                      color: widget.color,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}
