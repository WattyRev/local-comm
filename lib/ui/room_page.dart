import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../src/call_session.dart';
import '../src/hotspot.dart';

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
                const SizedBox(height: 16),
                Text(
                  'If you are in the same room, use headphones. The speaker plays a voice a moment after it arrives through the air.',
                  style: theme.textTheme.bodyMedium,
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
                      'Others scan this code to join the Wi-Fi, then open Local Comm.',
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
                if (session.peers.isEmpty)
                  const Text('Waiting for someone else to join.')
                else
                  for (final peer in session.peers)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(peer.name),
                      subtitle: Text(peer.link),
                    ),
                const SizedBox(height: 24),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.tonal(
                        onPressed: () => session.setMuted(!session.muted),
                        child: Text(session.muted ? 'Unmute' : 'Mute'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton.tonal(
                        onPressed: () => session.setSpeaker(!session.speakerOn),
                        child: Text(session.speakerOn ? 'Speaker' : 'Earpiece'),
                      ),
                    ),
                  ],
                ),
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
