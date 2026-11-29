/// Settings: everything a learner might want to change, in one place.
library;

import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../app_services.dart';
import '../platform/telemetry.dart' show setSharing;
import '../platform/sfx.dart';
import '../platform/speech.dart';
import '../platform/storage.dart';
import '../engine/goals.dart';
import 'goal_picker.dart';
import 'home_screen.dart' show HomeScreen;
import 'onboarding_screen.dart';
import 'reminder_sync.dart';
import 'ruby_text.dart';
import 'update_ui.dart';
import 'voice_picker.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, required this.services});
  final AppServices services;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  String _version = '';
  ({int model, int content, int progress, int cache})? _storage;
  String? _updateStatus;

  AppServices get _s => widget.services;

  @override
  void initState() {
    super.initState();
    _measure();
    PackageInfo.fromPlatform().then((i) {
      if (mounted) {
        setState(() => _version = '${i.version} (build ${i.buildNumber})');
      }
    }).ignore();
  }

  /// What the app keeps on this phone (the app itself is counted by Android separately).
  Future<void> _measure() async {
    try {
      final support = await getApplicationSupportDirectory();
      final temp = await getTemporaryDirectory();
      final r = (
        model: sizeOf(Directory(p.join(support.path, 'models'))),
        content: sizeOf(File(p.join(support.path, 'content.db'))),
        progress: sizeOf(Directory(p.join(support.path, 'events'))),
        cache: sizeOf(temp),
      );
      if (mounted) setState(() => _storage = r);
    } on Object {
      // not available (tests): the section stays hidden
    }
  }

  Future<void> _clearCache() async {
    final temp = await getTemporaryDirectory();
    final freed = cleanTemp(temp, includeAudioCache: true);
    _s.logger.log('settings.change', {
      'key': 'clear_cache',
      'from': null,
      'to': freed,
    });
    await _measure();
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Freed ${formatBytes(freed)}')));
    }
  }

  void _changed(String key, Object? from, Object? to) {
    _s.logger.log('settings.change', {'key': key, 'from': from, 'to': to});
    setState(() {});
  }

  Future<void> _checkUpdate() async {
    final u = _s.updater;
    if (u == null) return;
    setState(() => _updateStatus = 'Checking…');
    final info = await u.check();
    if (!mounted) return;
    if (info == null) {
      setState(
        () => _updateStatus = u.lastError == null
            ? 'You have the latest version.'
            : "Couldn't check: ${u.lastError}",
      );
    } else {
      setState(() => _updateStatus = null);
      await runUpdate(context, _s, info);
    }
  }

  Future<void> _deleteSpeechModel(SpeechEngine eng) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove the speech model?'),
        content: const Text(
          'Frees ${modelBytes ~/ 1000000} MB. Read aloud will ask to download it again.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    if (eng.modelDir.existsSync()) eng.modelDir.deleteSync(recursive: true);
    _changed('speech_model', 'installed', 'removed');
    await _measure();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = _s.prefs;
    Widget section(String title) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 24, 16, 6),
      child: Text(
        title,
        style: theme.textTheme.titleSmall?.copyWith(
          color: theme.colorScheme.primary,
        ),
      ),
    );
    final speech = _s.speech;
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(
              padding: const EdgeInsets.only(bottom: 32),
              children: [
                section('Reading'),
                SwitchListTile(
                  key: const ValueKey('set-speaker'),
                  title: const Text('I speak Cantonese'),
                  subtitle: const Text(
                    'On: the reading app (topics, characters, flashcards). '
                    'Off: newcomer mode (key words for daily life, said out loud).',
                  ),
                  value: p.isSpeaker,
                  onChanged: (v) {
                    p.level = v ? 'fluent' : 'new';
                    _changed('level', v ? 'new' : 'fluent', p.level);
                  },
                ),
                ListTile(
                  key: const ValueKey('set-goal'),
                  title: const Text('Your goal'),
                  subtitle: Text(goalById(p.goal).title),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () async {
                    if (await pickGoal(context, _s)) setState(() {});
                  },
                ),
                ListTile(
                  title: const Text('Jyutping help'),
                  subtitle: const Text(
                    'How quickly readings fade as you learn',
                  ),
                  trailing: SegmentedButton<int>(
                    key: const ValueKey('set-help'),
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: 1, label: Text('More')),
                      ButtonSegment(value: 0, label: Text('Normal')),
                      ButtonSegment(value: -1, label: Text('Less')),
                    ],
                    selected: {p.helpShift},
                    onSelectionChanged: (v) {
                      final from = p.helpShift;
                      p.helpShift = v.first;
                      _changed('help_shift', from, v.first);
                    },
                  ),
                ),
                ListTile(
                  title: const Text('Text size'),
                  subtitle: Slider(
                    key: const ValueKey('set-text-size'),
                    value: p.textScale,
                    min: 0.8,
                    max: 1.5,
                    divisions: 7,
                    label: '${(p.textScale * 100).round()}%',
                    onChanged: (v) => setState(() => p.textScale = v),
                    onChangeEnd: (v) => _changed('text_scale', null, v),
                  ),
                  trailing: Text(
                    '字',
                    style: chineseStyle(p.lang, fontSize: 22 * p.textScale),
                  ),
                ),
                SwitchListTile(
                  key: const ValueKey('set-share'),
                  title: const Text('Share anonymous usage and crash reports'),
                  subtitle: const Text(
                    'Helps find hard sentences and fix crashes. No name, no account, '
                    'nothing you type, paste or say.',
                  ),
                  value: p.shareData == true,
                  onChanged: (v) => setState(() => setSharing(_s, v)),
                ),
                SwitchListTile(
                  key: const ValueKey('set-sfx'),
                  title: const Text('Sound effects'),
                  subtitle: const Text(
                    'Soft sounds on taps, saves and results',
                  ),
                  value: p.soundEffects,
                  onChanged: (v) {
                    p.soundEffects = v;
                    if (v) _s.sound(Sfx.tap);
                    _changed('sound_effects', !v, v);
                  },
                ),
                ListTile(
                  key: const ValueKey('set-voice'),
                  leading: const Icon(Icons.record_voice_over_rounded),
                  title: const Text('Sentence voice'),
                  subtitle: Text(voiceLabel(_s)),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () async {
                    await showVoicePicker(
                      context,
                      _s,
                      onChanged: (from, to) => _changed('voice', from, to),
                    );
                    if (mounted) setState(() {});
                  },
                ),
                if (_s.reminders != null) ...[
                  section('Reminder'),
                  SwitchListTile(
                    key: const ValueKey('reminder-switch'),
                    title: const Text('Daily reminder'),
                    subtitle: Text(reminderLabel(_s)),
                    value: p.reminderOn,
                    onChanged: (on) async {
                      if (on && !await _s.reminders!.requestPermission()) {
                        return;
                      }
                      p.reminderOn = on;
                      await syncReminders(_s);
                      _changed('reminder', !on, on);
                    },
                  ),
                  ...reminderTimeTiles(context, _s, (from, to) {
                    _changed('reminder_minute', from, to);
                  }),
                ],
                // the technical settings, folded away (2026-11-29: Settings showed 17
                // items; the ones people change stay on top)
                ExpansionTile(
                  key: const ValueKey('advanced'),
                  title: const Text('Advanced'),
                  subtitle: const Text(
                    'Speech model, storage, updates, developer tools',
                  ),
                  children: [
                    if (speech != null) ...[
                      section('Read aloud'),
                      ListTile(
                        title: const Text('Speech model'),
                        subtitle: Text(
                          speech.installed
                              ? 'Installed (${modelBytes ~/ 1000000} MB, on this device only)'
                              : 'Downloads on first use (${modelBytes ~/ 1000000} MB)',
                        ),
                        trailing: speech.installed
                            ? TextButton(
                                onPressed: () => _deleteSpeechModel(speech),
                                child: const Text('Remove'),
                              )
                            : null,
                      ),
                    ],
                    if (_storage case final st?) ...[
                      section('Storage on this phone'),
                      ListTile(
                        key: const ValueKey('storage-model'),
                        dense: true,
                        title: const Text('Speech model (read aloud)'),
                        trailing: Text(formatBytes(st.model)),
                      ),
                      ListTile(
                        dense: true,
                        title: const Text('Content (sentences, dictionary)'),
                        trailing: Text(formatBytes(st.content)),
                      ),
                      ListTile(
                        dense: true,
                        title: const Text('Your progress'),
                        trailing: Text(formatBytes(st.progress)),
                      ),
                      ListTile(
                        key: const ValueKey('storage-cache'),
                        title: const Text(
                          'Cache (played clips, your last recording)',
                        ),
                        subtitle: const Text(
                          'Safe to clear; it refills as you play audio',
                        ),
                        trailing: TextButton(
                          onPressed: _clearCache,
                          child: Text('Clear ${formatBytes(st.cache)}'),
                        ),
                      ),
                    ],
                    if (_s.updater != null)
                      ListTile(
                        key: const ValueKey('check-update'),
                        title: const Text('Check for updates'),
                        subtitle: Text(_updateStatus ?? _version),
                        trailing: const Icon(Icons.system_update_rounded),
                        onTap: _checkUpdate,
                      ),
                    // developer tools (owner, 2026-11-17; kept for the launch): replay the
                    // first-run screens, progress untouched
                    ListTile(
                      key: const ValueKey('replay-onboarding'),
                      leading: const Icon(Icons.restart_alt_rounded),
                      title: const Text('Replay onboarding'),
                      subtitle: const Text(
                        'Go through the first-run screens again. Your progress is kept.',
                      ),
                      onTap: () {
                        final nav = Navigator.of(context);
                        p.saveSetupForReplay();
                        _s.logger.log('settings.change', {
                          'key': 'replay_onboarding',
                        });
                        nav.pushAndRemoveUntil(
                          MaterialPageRoute<void>(
                            builder: (_) => OnboardingScreen(
                              services: _s,
                              replay: true,
                              onDone: () => nav.pushAndRemoveUntil(
                                MaterialPageRoute<void>(
                                  builder: (_) => HomeScreen(services: _s),
                                ),
                                (_) => false,
                              ),
                            ),
                          ),
                          (_) => false,
                        );
                      },
                    ),
                    if (p.hasSavedSetup)
                      ListTile(
                        key: const ValueKey('restore-setup'),
                        leading: const Icon(
                          Icons.settings_backup_restore_rounded,
                        ),
                        title: const Text('Restore my original setup'),
                        subtitle: const Text(
                          'Leave the test: your mode, goal and other answers from before '
                          'the first replay come back.',
                        ),
                        onTap: () {
                          final nav = Navigator.of(context);
                          p.restoreSavedSetup();
                          _s.logger.log('settings.change', {
                            'key': 'restore_setup',
                          });
                          nav.pushAndRemoveUntil(
                            MaterialPageRoute<void>(
                              builder: (_) => HomeScreen(services: _s),
                            ),
                            (_) => false,
                          );
                        },
                      ),
                  ],
                ),
                ListTile(
                  title: const Text('About DuckLearn'),
                  subtitle: Text(
                    'Learn to read Cantonese with real Hong Kong and Macau sentences. '
                    '${Platform.operatingSystem} · $_version',
                  ),
                  onTap: () => showLicensePage(
                    context: context,
                    applicationName: 'DuckLearn',
                    applicationVersion: _version,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
