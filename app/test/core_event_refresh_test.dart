import 'dart:async';

import 'package:baidupcs_app/data/core_event_refresh.dart';
import 'package:baidupcs_app/data/core_events.dart';
import 'package:flutter_test/flutter_test.dart';

CoreEvent _event(
  String category,
  String type, {
  int seq = 1,
  String taskId = 'task',
  String payload = '{}',
}) {
  return CoreEvent(
    seq: seq,
    category: category,
    eventType: type,
    taskId: taskId,
    isActive: true,
    payloadJson: payload,
  );
}

void main() {
  testWidgets(
    'CoreEventRefreshBatcher ignores heartbeats/other categories, merges a fixed window (not extended by later events), and starts a fresh window afterwards',
    (tester) async {
      final List<List<CoreEvent>> calls = <List<CoreEvent>>[];
      final CoreEventRefreshBatcher batcher = CoreEventRefreshBatcher(
        categories: const <String>{'backup'},
        window: const Duration(milliseconds: 400),
        onRefresh: (List<CoreEvent> events) async {
          calls.add(events);
        },
      );

      // Heartbeat, transfer heartbeats and unrelated families are ignored.
      batcher.add(_event('core', 'heartbeat'));
      batcher.add(_event('upload', 'progress'));
      batcher.add(_event('download', 'progress'));
      batcher.add(_event('share_sync', 'scan_progress'));
      await tester.pump(const Duration(milliseconds: 600));
      expect(calls, isEmpty);
      expect(batcher.hasPendingWindow, isFalse);

      // First event opens the fixed window; the remaining events merge into it.
      batcher.add(_event('backup', 'progress', seq: 1));
      expect(batcher.hasPendingWindow, isTrue);
      await tester.pump(const Duration(milliseconds: 250));
      batcher.add(_event('backup', 'file_progress', seq: 2));
      batcher.add(_event('backup', 'progress', seq: 3));
      await tester.pump(const Duration(milliseconds: 149));
      expect(calls, isEmpty);
      await tester.pump(const Duration(milliseconds: 2));
      expect(calls, hasLength(1));
      expect(calls.single.map((CoreEvent e) => e.seq), <int>[1, 2, 3]);

      // A trailing event does NOT extend the window: first event at t=0,
      // trailing at t=300, still fires at t=400 (not t=700).
      batcher.add(_event('backup', 'progress', seq: 4));
      await tester.pump(const Duration(milliseconds: 300));
      batcher.add(_event('backup', 'progress', seq: 5));
      await tester.pump(const Duration(milliseconds: 101));
      expect(calls, hasLength(2));
      expect(calls.last.map((CoreEvent e) => e.seq), <int>[4, 5]);

      // No pending work/timers after the burst.
      await tester.pump(const Duration(seconds: 2));
      expect(calls, hasLength(2));
      batcher.dispose();
    },
  );

  testWidgets(
    'lagged/resync bypass the window immediately, merge pending window events, cancel the pending timer, and are not followed by a redundant window refresh',
    (tester) async {
      final List<List<CoreEvent>> calls = <List<CoreEvent>>[];
      final CoreEventRefreshBatcher batcher = CoreEventRefreshBatcher(
        categories: const <String>{'share_sync'},
        window: const Duration(milliseconds: 450),
        onRefresh: (List<CoreEvent> events) async {
          calls.add(events);
        },
      );

      batcher.add(_event('share_sync', 'scan_progress', seq: 1));
      await tester.pump(const Duration(milliseconds: 100));
      batcher.add(_event('core', 'lagged', seq: 0, payload: '{"skipped":7}'));
      await tester.pump();
      expect(calls, hasLength(1));
      expect(calls.single.map((CoreEvent e) => e.eventType), <String>[
        'scan_progress',
        'lagged',
      ]);
      // The pending 450ms window was cancelled: no duplicate refresh.
      await tester.pump(const Duration(milliseconds: 600));
      expect(calls, hasLength(1));

      batcher.add(_event('core', 'resync', seq: 0, taskId: 'account'));
      await tester.pump();
      expect(calls, hasLength(2));
      expect(calls.last.single.isResync, isTrue);
      await tester.pump(const Duration(milliseconds: 600));
      expect(calls, hasLength(2));
      batcher.dispose();
    },
  );

  testWidgets(
    'events arriving during an in-flight refresh trigger exactly one follow-up containing all of them; events during the follow-up trigger the next one',
    (tester) async {
      final List<List<CoreEvent>> calls = <List<CoreEvent>>[];
      final List<Completer<void>> gates = <Completer<void>>[
        Completer<void>(),
        Completer<void>(),
      ];
      final CoreEventRefreshBatcher batcher = CoreEventRefreshBatcher(
        categories: const <String>{'backup'},
        window: const Duration(milliseconds: 450),
        onRefresh: (List<CoreEvent> events) async {
          final int index = calls.length;
          calls.add(events);
          if (index < gates.length) await gates[index].future;
        },
      );

      batcher.add(_event('backup', 'progress', seq: 1));
      await tester.pump(const Duration(milliseconds: 450));
      expect(calls, hasLength(1));
      expect(batcher.isInFlight, isTrue);

      // Many events during the first refresh are queued, not started concurrently.
      batcher.add(_event('backup', 'file_progress', seq: 2));
      batcher.add(_event('backup', 'progress', seq: 3));
      await tester.pump(const Duration(milliseconds: 1000));
      expect(calls, hasLength(1));

      // Completing the first starts exactly one follow-up with all queued events.
      gates[0].complete();
      await tester.pump();
      await tester.pump();
      expect(calls, hasLength(2));
      expect(calls.last.map((CoreEvent e) => e.seq), <int>[2, 3]);
      expect(batcher.isInFlight, isTrue);

      // A new event during the follow-up is queued for one more run.
      batcher.add(_event('backup', 'completed', seq: 4));
      await tester.pump(const Duration(milliseconds: 600));
      expect(calls, hasLength(2));
      gates[1].complete();
      await tester.pump();
      await tester.pump();
      expect(calls, hasLength(3));
      expect(calls.last.map((CoreEvent e) => e.seq), <int>[4]);
      await tester.pump(const Duration(seconds: 1));
      expect(calls, hasLength(3));
      expect(batcher.isInFlight, isFalse);
      batcher.dispose();
    },
  );

  testWidgets(
    'reset drops pending windows/follow-ups and makes an old in-flight callback unable to reschedule; dispose cancels pending work; refresh errors are swallowed',
    (tester) async {
      final List<List<CoreEvent>> calls = <List<CoreEvent>>[];
      final Completer<void> firstGate = Completer<void>();
      bool failNext = true;
      final CoreEventRefreshBatcher batcher = CoreEventRefreshBatcher(
        categories: const <String>{'share_sync'},
        window: const Duration(milliseconds: 450),
        onRefresh: (List<CoreEvent> events) async {
          calls.add(events);
          if (failNext) {
            failNext = false;
            throw StateError('silent failure');
          }
          if (calls.length == 2) await firstGate.future;
        },
      );

      // Errors never escape and later events still work.
      batcher.add(_event('share_sync', 'run_started', seq: 1));
      await tester.pump(const Duration(milliseconds: 450));
      expect(calls, hasLength(1));
      batcher.add(_event('share_sync', 'scan_progress', seq: 2));
      await tester.pump(const Duration(milliseconds: 450));
      expect(calls, hasLength(2));
      expect(batcher.isInFlight, isTrue);

      // Queue a follow-up and a pending reset: reset invalidates both.
      batcher.add(_event('share_sync', 'item_progress', seq: 3));
      batcher.reset();
      expect(batcher.isInFlight, isFalse);
      expect(batcher.hasPendingWindow, isFalse);
      firstGate.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(calls, hasLength(2));

      // The batcher remains usable after reset.
      batcher.add(_event('share_sync', 'run_completed', seq: 4));
      await tester.pump(const Duration(milliseconds: 450));
      expect(calls, hasLength(3));
      expect(calls.last.single.seq, 4);

      // acknowledgeManualRefresh clears a pending fixed window.
      batcher.add(_event('share_sync', 'run_started', seq: 5));
      batcher.acknowledgeManualRefresh();
      await tester.pump(const Duration(milliseconds: 600));
      expect(calls, hasLength(3));

      // dispose drops pending window events and ignores later adds.
      batcher.add(_event('share_sync', 'run_failed', seq: 6));
      batcher.dispose();
      batcher.add(_event('share_sync', 'run_failed', seq: 7));
      await tester.pump(const Duration(seconds: 1));
      expect(calls, hasLength(3));
      expect(batcher.hasPendingWindow, isFalse);
    },
  );
}
