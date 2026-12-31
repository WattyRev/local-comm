import 'package:material_ui/material_ui.dart';

import '../src/call_session.dart';
import '../src/mesh.dart';
import '../src/music.dart';

/// Starts, adjusts and stops music shared with the room.
class MusicPanel extends StatelessWidget {
  const MusicPanel({super.key, required this.session});

  final CallSession session;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final music = session.music;
    final sharerName = session.musicSharerName;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Music', style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        if (session.sharingMusic)
          ..._controls(context, music)
        else if (sharerName != null)
          Text('$sharerName is sharing music.')
        else if (session.canShareMusic)
          OutlinedButton.icon(
            onPressed: session.canSpeak ? () => _choose(context) : null,
            icon: const Icon(Icons.music_note),
            label: const Text('Share music'),
          )
        else
          const Text('Nobody is sharing music.'),
      ],
    );
  }

  List<Widget> _controls(BuildContext context, MusicShare music) {
    final fromFiles = music.source == MusicSource.files;
    final title = fromFiles
        ? music.files[music.fileIndex].name
        : music.app?.label ?? 'Any app';
    return [
      Text(
        fromFiles && music.files.length > 1
            ? '$title (${music.fileIndex + 1} of ${music.files.length})'
            : title,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      if (session.peers.isEmpty)
        const Text('The room will hear it once someone else joins.')
      else if (!fromFiles)
        const Text('Play something in that app to share it.'),
      if (music.notice != null) ...[
        const SizedBox(height: 8),
        Text(
          music.notice!,
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      ],
      if (session.audioOutput == AudioOutput.speaker) ...[
        const SizedBox(height: 8),
        const Text(
          'Use headphones so your microphone does not pick up the music.',
        ),
      ],
      const SizedBox(height: 8),
      _LevelSlider(
        label: 'Music level',
        icon: Icons.music_note,
        value: music.musicLevel,
        onChanged: (value) => music.setLevels(music: value),
      ),
      _LevelSlider(
        label: 'Microphone level',
        icon: Icons.mic,
        value: music.micLevel,
        onChanged: (value) => music.setLevels(mic: value),
      ),
      if (!fromFiles)
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Match the room\'s timing'),
          subtitle: const Text(
            'Delays the music on this phone to line up with everyone else',
          ),
          value: music.matchRoom,
          onChanged: music.setMatchRoom,
        ),
      if (music.matchRoom)
        _LevelSlider(
          label: 'Delay on this phone',
          icon: Icons.timer_outlined,
          value: music.delayMs / MusicShare.maxDelayMs,
          text: '${music.delayMs} ms',
          onChanged: (value) =>
              music.setDelay((value * MusicShare.maxDelayMs / 10).round() * 10),
        ),
      Row(
        children: [
          if (fromFiles) ...[
            IconButton(
              tooltip: 'Previous file',
              icon: const Icon(Icons.skip_previous),
              onPressed: music.fileIndex > 0 ? () => music.skip(-1) : null,
            ),
            IconButton(
              tooltip: music.playing ? 'Pause music' : 'Play music',
              icon: Icon(music.playing ? Icons.pause : Icons.play_arrow),
              onPressed: () => music.setPlaying(!music.playing),
            ),
            IconButton(
              tooltip: 'Next file',
              icon: const Icon(Icons.skip_next),
              onPressed: music.fileIndex < music.files.length - 1
                  ? () => music.skip(1)
                  : null,
            ),
          ],
          const Spacer(),
          TextButton.icon(
            onPressed: session.stopMusic,
            icon: const Icon(Icons.stop),
            label: const Text('Stop sharing'),
          ),
        ],
      ),
    ];
  }

  Future<void> _choose(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final canCapture = await session.music.canCapture();
      if (!context.mounted) {
        return;
      }
      final source = await showModalBottomSheet<MusicSource>(
        context: context,
        showDragHandle: true,
        builder: (context) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                enabled: canCapture,
                leading: const Icon(Icons.apps),
                title: const Text('From another app'),
                subtitle: Text(
                  canCapture
                      ? 'Android will ask to share your screen. Only sound is sent.'
                      : 'Needs Android 10 or newer',
                ),
                onTap: () => Navigator.pop(context, MusicSource.app),
              ),
              ListTile(
                leading: const Icon(Icons.audio_file),
                title: const Text('Audio files'),
                subtitle: const Text('Choose one or more files on this phone'),
                onTap: () => Navigator.pop(context, MusicSource.files),
              ),
            ],
          ),
        ),
      );
      String? failure;
      if (source == MusicSource.files) {
        final files = await session.music.pickFiles();
        if (files.isNotEmpty) {
          failure = await session.shareFiles(files);
        }
      } else if (source == MusicSource.app) {
        final apps = await session.music.listApps();
        if (!context.mounted) {
          return;
        }
        final choice = await _chooseApp(context, apps);
        if (choice != null) {
          failure = await session.shareApp(choice.app);
        }
      }
      if (failure != null) {
        messenger.showSnackBar(SnackBar(content: Text(failure)));
      }
    } catch (error) {
      debugPrint('Music sharing failed: $error');
      messenger.showSnackBar(
        const SnackBar(content: Text('Could not share that audio.')),
      );
    }
  }

  Future<_AppChoice?> _chooseApp(BuildContext context, List<MusicApp> apps) {
    return showModalBottomSheet<_AppChoice>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final app in apps)
              ListTile(
                leading: const Icon(Icons.library_music),
                title: Text(app.label),
                onTap: () => Navigator.pop(context, _AppChoice(app)),
              ),
            ListTile(
              leading: const Icon(Icons.surround_sound),
              title: const Text('Any app'),
              subtitle: const Text(
                'Shares all media sound, including videos and games',
              ),
              onTap: () => Navigator.pop(context, const _AppChoice(null)),
            ),
          ],
        ),
      ),
    );
  }
}

/// Tells "any app" apart from closing the sheet.
class _AppChoice {
  const _AppChoice(this.app);

  final MusicApp? app;
}

class _LevelSlider extends StatelessWidget {
  const _LevelSlider({
    required this.label,
    required this.icon,
    required this.value,
    required this.onChanged,
    this.text,
  });

  final String label;
  final IconData icon;
  final double value;
  final ValueChanged<double> onChanged;
  final String? text;

  @override
  Widget build(BuildContext context) {
    final shown = text ?? '${(value * 100).round()}%';
    return Row(
      children: [
        Icon(icon),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('$label: $shown'),
              Slider(
                value: value.clamp(0, 1),
                semanticFormatterCallback: (_) => '$label $shown',
                onChanged: onChanged,
              ),
            ],
          ),
        ),
      ],
    );
  }
}
