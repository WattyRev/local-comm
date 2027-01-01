import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../src/call_session.dart';
import '../src/hotspot.dart';
import '../src/mesh.dart';
import '../src/theme_controller.dart';
import 'app_drawer.dart';
import 'music_panel.dart';

class RoomPage extends StatefulWidget {
  const RoomPage({
    super.key,
    required this.session,
    this.showConnectionSettingsOnOpen = false,
    this.themeController,
  });

  final CallSession session;
  final bool showConnectionSettingsOnOpen;

  /// Appearance preference shared with the app; owned here when omitted.
  final ThemeController? themeController;

  @override
  State<RoomPage> createState() => _RoomPageState();
}

class _RoomPageState extends State<RoomPage> {
  bool _leaving = false;

  late final bool _ownsThemeController = widget.themeController == null;
  late final ThemeController _themeController =
      widget.themeController ?? ThemeController();

  CallSession get session => widget.session;

  @override
  void initState() {
    super.initState();
    session.addListener(_onSessionChanged);
    if (session.roomClosed) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _onSessionChanged());
    } else if (widget.showConnectionSettingsOnOpen && session.isHost) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _showConnectionSettings();
        }
      });
    }
  }

  @override
  void dispose() {
    if (_ownsThemeController) {
      _themeController.dispose();
    }
    session.removeListener(_onSessionChanged);
    super.dispose();
  }

  void _onSessionChanged() {
    if (!mounted || _leaving || !session.roomClosed) {
      return;
    }
    _leaving = true;
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          _confirmLeave();
        }
      },
      child: ListenableBuilder(
        listenable: session,
        builder: (context, _) {
          return Scaffold(
            drawer: AppDrawer(themeController: _themeController),
            appBar: AppBar(
              titleSpacing: 24,
              title: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (session.code != null) ...[
                      Text('Code ${session.code}'),
                      const SizedBox(width: 20),
                    ] else ...[
                      const Text('Open room'),
                      const SizedBox(width: 20),
                    ],
                    Semantics(
                      label: session.people == 1
                          ? '1 person'
                          : '${session.people} people',
                      excludeSemantics: true,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.people),
                          const SizedBox(width: 6),
                          Text('${session.people}'),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                if (session.isHost)
                  IconButton(
                    tooltip: 'Connection settings',
                    icon: const Icon(Icons.settings),
                    onPressed: _showConnectionSettings,
                  ),
                const SizedBox(width: 8),
              ],
            ),
            body: ListView(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
              children: [
                if (session.notice != null) ...[
                  Text(session.notice!),
                  const SizedBox(height: 16),
                ],
                Text('My controls', style: theme.textTheme.titleMedium),
                const SizedBox(height: 8),
                _LabeledSwitch(
                  name: 'Microphone',
                  offLabel: session.canSpeak ? 'Muted' : 'Muted by host',
                  offIcon: Icons.mic_off,
                  onLabel: 'Unmuted',
                  onIcon: Icons.mic,
                  value: !session.muted,
                  onChanged: session.canSpeak
                      ? (value) => session.setMuted(!value)
                      : null,
                ),
                if (!session.canSpeak) ...[
                  const SizedBox(height: 4),
                  Text(
                    'The host has muted you. You can unmute once they allow you to speak.',
                    style: theme.textTheme.bodyMedium,
                  ),
                ],
                const SizedBox(height: 8),
                _LabeledSwitch(
                  name: 'Speaker',
                  offLabel: _privateOutput.label,
                  offIcon: switch (_privateOutput) {
                    AudioOutput.headphones => Icons.headphones,
                    AudioOutput.bluetooth => Icons.bluetooth_audio,
                    _ => Icons.phone_in_talk,
                  },
                  onLabel: AudioOutput.speaker.label,
                  onIcon: Icons.volume_up,
                  value: session.speakerOn,
                  onChanged: (_) => session.toggleAudioOutput(),
                ),
                const SizedBox(height: 24),
                MusicPanel(session: session),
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
                const SizedBox(height: 32),
                FilledButton.icon(
                  style: _leaveStyle(context),
                  onPressed: _confirmLeave,
                  icon: const Icon(Icons.logout),
                  label: const Text('Leave'),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  /// What the speaker switch changes to when it is turned off.
  AudioOutput get _privateOutput =>
      session.connectedHeadset ?? AudioOutput.earpiece;

  ButtonStyle _leaveStyle(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return FilledButton.styleFrom(
      backgroundColor: colors.error,
      foregroundColor: colors.onError,
    );
  }

  void _showConnectionSettings() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => _ConnectionSettings(session: session),
    );
  }

  Future<void> _confirmLeave() async {
    if (_leaving) {
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Leave room?'),
        content: Text(
          session.isHost
              ? 'You are the host, so this closes the room for everyone.'
              : 'You will stop hearing the others in this room.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: _leaveStyle(context),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Leave'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) {
      return;
    }
    _leaving = true;
    try {
      await session.leave();
      if (mounted) {
        Navigator.of(context).pop();
      }
    } finally {
      _leaving = false;
    }
  }
}

/// A switch with each state named on its own side.
class _LabeledSwitch extends StatelessWidget {
  const _LabeledSwitch({
    required this.name,
    required this.offLabel,
    required this.offIcon,
    required this.onLabel,
    required this.onIcon,
    required this.value,
    required this.onChanged,
  });

  final String name;
  final String offLabel;
  final IconData offIcon;
  final String onLabel;
  final IconData onIcon;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(child: _side(context, offLabel, offIcon, false)),
        Semantics(
          label: name,
          child: Switch(value: value, onChanged: onChanged),
        ),
        Expanded(child: _side(context, onLabel, onIcon, true)),
      ],
    );
  }

  Widget _side(BuildContext context, String label, IconData icon, bool side) {
    final theme = Theme.of(context);
    final selected = value == side;
    final color = selected
        ? theme.colorScheme.primary
        : theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.6);
    final change = onChanged;
    return Semantics(
      selected: selected,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: selected || change == null ? null : () => change(side),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            children: [
              Icon(icon, size: 28, color: color),
              const SizedBox(height: 4),
              Text(
                label,
                textAlign: TextAlign.center,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: color,
                  fontWeight: selected ? FontWeight.bold : null,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The host's address and hotspot, for phones that cannot find the room.
class _ConnectionSettings extends StatefulWidget {
  const _ConnectionSettings({required this.session});

  final CallSession session;

  @override
  State<_ConnectionSettings> createState() => _ConnectionSettingsState();
}

class _ConnectionSettingsState extends State<_ConnectionSettings> {
  // Shown here because the sheet would cover a snack bar.
  String? _failure;
  String? _selectedAddress;
  bool _talkMode = false;
  bool _copied = false;

  Future<void> _startHotspot() async {
    setState(() => _failure = null);
    final failure = await widget.session.startHotspot();
    if (mounted) {
      setState(() => _failure = failure);
    }
  }

  Future<void> _saveRequireCode(bool required) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setBool('require_room_code', required);
  }

  String? _effectiveAddress(List<String> addresses) {
    if (addresses.isEmpty) {
      return null;
    }
    if (_selectedAddress != null && addresses.contains(_selectedAddress)) {
      return _selectedAddress;
    }
    return addresses.first;
  }

  static String _webUrl(
    String address,
    int port,
    String? code, {
    bool secure = false,
  }) {
    final base = '${secure ? 'https' : 'http'}://$address:$port/';
    return code == null ? base : '$base#code=$code';
  }

  Future<void> _copyLink(String url) async {
    await Clipboard.setData(ClipboardData(text: url));
    if (mounted) {
      setState(() => _copied = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final session = widget.session;
    return SafeArea(
      child: ListenableBuilder(
        listenable: session,
        builder: (context, _) {
          final credentials = session.hotspot;
          return SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Access', style: theme.textTheme.titleMedium),
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Require room code'),
                  subtitle: Text(
                    session.requiresCode
                        ? 'People need code ${session.code} to join.'
                        : 'Anyone on this Wi-Fi can join, no code needed.',
                  ),
                  value: session.requiresCode,
                  onChanged: (value) {
                    unawaited(session.setRequireCode(value));
                    unawaited(_saveRequireCode(value));
                  },
                ),
                const SizedBox(height: 24),
                Text('Address', style: theme.textTheme.titleMedium),
                const SizedBox(height: 8),
                if (session.addresses.isEmpty)
                  const Text('Waiting for a local address.')
                else
                  for (final address in session.addresses)
                    Text('$address:${session.port}'),
                if (Platform.isAndroid) ...[
                  const SizedBox(height: 24),
                  Text('Hotspot', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 8),
                  FilledButton.tonal(
                    onPressed: session.hotspotRunning ? null : _startHotspot,
                    child: Text(
                      session.hotspotRunning
                          ? 'Hotspot is on'
                          : 'Start a hotspot',
                    ),
                  ),
                ],
                if (_failure != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    _failure!,
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ],
                if (session.hotspotRunning &&
                    credentials != null &&
                    credentials.canShare) ...[
                  const SizedBox(height: 16),
                  Text('1. Join the Wi-Fi', style: theme.textTheme.titleSmall),
                  const SizedBox(height: 4),
                  const Text(
                    'Others scan this code to join the Wi-Fi, then open Bridle or scan the page code below.',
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
                  Text(credentials.ssid!, textAlign: TextAlign.center),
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
                if (session.addresses.isNotEmpty && session.port != null) ...[
                  const SizedBox(height: 24),
                  Text(
                    'Join in a browser',
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  if (session.hotspotRunning &&
                      credentials != null &&
                      credentials.canShare) ...[
                    Text('2. Open the page', style: theme.textTheme.titleSmall),
                    const SizedBox(height: 4),
                  ],
                  if (session.addresses.length > 1) ...[
                    const Text(
                      'Choose the Wi-Fi or hotspot address for the link.',
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final address in session.addresses)
                          ChoiceChip(
                            label: Text(address),
                            selected:
                                _effectiveAddress(session.addresses) == address,
                            onSelected: (_) => setState(() {
                              _selectedAddress = address;
                              _copied = false;
                            }),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (session.securePort != null) ...[
                    SegmentedButton<bool>(
                      segments: const [
                        ButtonSegment<bool>(
                          value: false,
                          label: Text('Listen only'),
                        ),
                        ButtonSegment<bool>(
                          value: true,
                          label: Text('Listen & talk'),
                        ),
                      ],
                      selected: {_talkMode},
                      onSelectionChanged: (selection) => setState(() {
                        _talkMode = selection.first;
                        _copied = false;
                      }),
                    ),
                    const SizedBox(height: 12),
                  ],
                  Builder(
                    builder: (context) {
                      final address = _effectiveAddress(session.addresses)!;
                      final talk = _talkMode && session.securePort != null;
                      final url = _webUrl(
                        address,
                        talk ? session.securePort! : session.port!,
                        session.code,
                        secure: talk,
                      );
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SelectableText(url),
                          const SizedBox(height: 4),
                          Text(
                            talk
                                ? 'Browsers need HTTPS for the microphone, so accept the certificate warning to open this link. On iPhone use Chrome, not Safari.'
                                : session.requiresCode
                                ? 'Anyone with this link or QR code can join without typing the code.'
                                : 'Anyone on this network with this link or QR code can join.',
                            style: theme.textTheme.bodySmall,
                          ),
                          const SizedBox(height: 12),
                          OutlinedButton.icon(
                            onPressed: () => _copyLink(url),
                            icon: Icon(_copied ? Icons.check : Icons.copy),
                            label: Text(_copied ? 'Copied' : 'Copy link'),
                          ),
                          const SizedBox(height: 12),
                          Center(
                            child: QrImageView(
                              data: url,
                              size: 180,
                              backgroundColor: Colors.white,
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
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
