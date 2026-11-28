// "5 minutes" on Home: a timed reader session keeps topping itself up while there is
// time, and ends on the summary once the time is up (after the sentence on screen).
// Real content.db.
import 'dart:io';

import 'package:duk/app_services.dart';
import 'package:duk/data/content_db.dart';
import 'package:duk/data/prefs.dart';
import 'package:duk/engine/learner_model.dart';
import 'package:duk/engine/memory.dart';
import 'package:duk/events/event_logger.dart';
import 'package:duk/events/event_store.dart';
import 'package:duk/ui/reader_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'reader_steps.dart';

void main() {
  const dbPath = 'assets/content/content.db';
  final hasDb = File(dbPath).existsSync();

  testWidgets('a 5-minute session goes past its first batch and stops on time', (
    t,
  ) async {
    await t.binding.setSurfaceSize(const Size(500, 900));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final db = ContentDb.open(dbPath);
    addTearDown(db.close);
    final store = MemoryEventStore();
    var now = DateTime.utc(2026, 11, 28, 9);
    final memory = Memory();
    final services = AppServices(
      content: db,
      memory: memory,
      learner: LearnerModel(memory),
      logger: EventLogger(
        store: store,
        deviceId: 'test',
        deviceKind: 'windows',
        appVersion: 'test',
        contentVersion: db.contentVersion,
        clock: () => now,
      ),
      playAudio: (path) async {},
      prefs: Prefs.memory(),
    );
    await t.pumpWidget(
      MaterialApp(
        home: ReaderScreen(
          services: services,
          title: '5 minutes',
          sentences: db.allSentences('yue'),
          lang: 'yue',
          mode: 'five_min',
          count: 2,
          maxNew: 4,
          timeLimit: const Duration(minutes: 5),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('About 5 min left'), findsOneWidget);

    // a batch of 2, but with time left a third sentence comes
    for (var i = 0; i < 3; i++) {
      now = now.add(const Duration(seconds: 30));
      await finishSentence(t);
      expect(find.byKey(const ValueKey('done')), findsNothing);
    }
    expect(find.text('About 4 min left'), findsOneWidget);

    // time runs out while reading: this sentence is still finished, then the summary
    now = now.add(const Duration(minutes: 4));
    await t.pump(const Duration(seconds: 15));
    expect(find.text('Last one'), findsOneWidget);
    await finishSentence(t);
    expect(find.byKey(const ValueKey('done')), findsOneWidget);
    final end = store.readAll().where((e) => e.type == 'session.end').single;
    expect(end.payload['reason'], 'time_up');
    expect(end.payload['items_done'], 4);
  }, skip: !hasDb);
}
