import 'dart:async';

import 'package:baidupcs_app/data/core_events.dart';
import 'package:baidupcs_app/data/fake_core_events_source.dart';
import 'package:baidupcs_app/data/ffi/ffi_core_events_source.dart';
import 'package:baidupcs_app/src/rust/api/core_api.dart' as rust;
import 'package:flutter_test/flutter_test.dart';

rust.CoreEventDto _dto({
  BigInt? seq,
  String category = 'download',
  String eventType = 'progress',
  String taskId = 'dl-1',
  bool isActive = true,
  String payloadJson = '{"task_id":"dl-1","progress":0.5}',
}) {
  return rust.CoreEventDto(
    seq: seq ?? BigInt.one,
    category: category,
    eventType: eventType,
    taskId: taskId,
    isActive: isActive,
    payloadJson: payloadJson,
  );
}

class _ThrowOnceSource implements CoreEventsSource {
  int watchCalls = 0;
  final StreamController<CoreEvent> controller =
      StreamController<CoreEvent>.broadcast();

  @override
  Stream<CoreEvent> watch() {
    watchCalls++;
    if (watchCalls == 1) throw StateError('cannot open event stream');
    return controller.stream;
  }

  Future<void> dispose() => controller.close();
}

CoreEvent _downloadProgress({int seq = 1}) => CoreEvent(
  seq: seq,
  category: 'download',
  eventType: 'progress',
  taskId: 'dl-1',
  isActive: true,
  payloadJson: '{}',
);

void main() {
  group('CoreEvent / mapCoreEventDto', () {
    test('heartbeat is filtered and never mapped', () {
      expect(
        mapCoreEventDto(_dto(category: 'core', eventType: 'heartbeat')),
        isNull,
      );
      expect(
        mapCoreEventDto(
          _dto(category: ' CORE ', eventType: ' HeartBeat ', payloadJson: '{}'),
        ),
        isNull,
      );
    });

    test('maps regular event fields and clamps seq safely', () {
      final CoreEvent? mapped = mapCoreEventDto(
        _dto(
          seq: BigInt.parse('9007199254740993'),
          category: ' upload ',
          eventType: ' status_changed ',
          taskId: 'up-9',
          isActive: false,
          payloadJson: '{"status":"paused"}',
        ),
      );
      expect(mapped, isNotNull);
      expect(mapped!.seq, 9007199254740993);
      expect(mapped.category, 'upload');
      expect(mapped.eventType, 'status_changed');
      expect(mapped.normalizedCategory, 'upload');
      expect(mapped.normalizedEventType, 'status_changed');
      expect(mapped.taskId, 'up-9');
      expect(mapped.isActive, isFalse);
      expect(mapped.payloadJson, '{"status":"paused"}');
      expect(mapped.isHeartbeat, isFalse);
      expect(mapped.isLagged, isFalse);
      expect(mapped.isResync, isFalse);

      expect(
        mapCoreEventDto(
          _dto(seq: BigInt.parse('99999999999999999999999999')),
        )!.seq,
        0x7fffffffffffffff,
      );
      expect(mapCoreEventDto(_dto(seq: BigInt.from(-5)))!.seq, 0);
    });

    test(
      'unknown categories / event types map as plain data without throwing',
      () {
        final CoreEvent? mapped = mapCoreEventDto(
          _dto(
            category: ' future_domain ',
            eventType: 'brand_new_event',
            taskId: '',
            isActive: false,
            payloadJson: 'not-json{{{',
          ),
        );
        expect(mapped, isNotNull);
        expect(mapped!.category, 'future_domain');
        expect(mapped.eventType, 'brand_new_event');
        expect(mapped.skipped, 0);
        expect(mapped.isHeartbeat, isFalse);
        expect(mapped.isLagged, isFalse);
      },
    );

    test('lagged events map with safe skipped parsing', () {
      final CoreEvent? lagged = mapCoreEventDto(
        _dto(
          seq: BigInt.zero,
          category: 'core',
          eventType: 'lagged',
          taskId: '',
          isActive: false,
          payloadJson: '{"skipped": 42}',
        ),
      );
      expect(lagged!.isLagged, isTrue);
      expect(lagged.isResync, isFalse);
      expect(lagged.isHeartbeat, isFalse);
      expect(lagged.skipped, 42);

      CoreEvent laggedWith(String payload) => CoreEvent(
        seq: 0,
        category: 'core',
        eventType: 'lagged',
        taskId: '',
        isActive: false,
        payloadJson: payload,
      );
      expect(laggedWith('').skipped, 0);
      expect(laggedWith('not json').skipped, 0);
      expect(laggedWith('[]').skipped, 0);
      expect(laggedWith('{"skipped": -3}').skipped, 0);
      expect(laggedWith('{"skipped": "7"}').skipped, 7);
      expect(laggedWith('{"skipped": 3.0}').skipped, 3);
      expect(laggedWith('{"skipped": null}').skipped, 0);
      expect(laggedWith('{"other": 9}').skipped, 0);
      // Non-lagged events always report zero skipped.
      expect(_downloadProgress().skipped, 0);
    });

    test(
      'classification helpers recognise synthetic resync and core signals',
      () {
        const CoreEvent resync = CoreEvent(
          seq: 0,
          category: 'core',
          eventType: 'resync',
          taskId: '',
          isActive: false,
          payloadJson: '{}',
        );
        expect(resync.isResync, isTrue);
        expect(resync.isLagged, isFalse);
        expect(resync.isHeartbeat, isFalse);
        expect(
          const CoreEvent(
            seq: 1,
            category: 'CORE',
            eventType: 'Heartbeat',
            taskId: '',
            isActive: false,
            payloadJson: '{}',
          ).isHeartbeat,
          isTrue,
        );
      },
    );
  });

  group('FfiCoreEventsSource', () {
    test(
      'forwards mapped events, filters heartbeats and stops after cancel',
      () async {
        final StreamController<rust.CoreEventDto> controller =
            StreamController<rust.CoreEventDto>();
        int subscribeCalls = 0;
        final FfiCoreEventsSource source = FfiCoreEventsSource(
          subscribe: () {
            subscribeCalls++;
            return controller.stream;
          },
        );
        final List<CoreEvent> received = <CoreEvent>[];
        final StreamSubscription<CoreEvent> subscription = source
            .watch()
            .listen(received.add);
        expect(subscribeCalls, 1);

        controller.add(_dto(category: 'core', eventType: 'heartbeat'));
        controller.add(
          _dto(seq: BigInt.from(2), taskId: 'dl-1', eventType: 'progress'),
        );
        controller.add(_dto(category: 'core', eventType: 'heartbeat'));
        controller.add(
          _dto(
            seq: BigInt.from(3),
            category: 'upload',
            eventType: 'completed',
            taskId: 'up-3',
            isActive: false,
          ),
        );
        controller.add(
          _dto(
            seq: BigInt.zero,
            category: 'core',
            eventType: 'lagged',
            taskId: '',
            isActive: false,
            payloadJson: '{"skipped":9}',
          ),
        );
        controller.add(_dto(category: 'core', eventType: 'heartbeat'));
        await pumpEventQueue();

        expect(received.map((CoreEvent e) => e.eventType), <String>[
          'progress',
          'completed',
          'lagged',
        ]);
        expect(received[0].seq, 2);
        expect(received[1].taskId, 'up-3');
        expect(received[2].isLagged, isTrue);
        expect(received[2].skipped, 9);
        expect(received.any((CoreEvent e) => e.isHeartbeat), isFalse);

        await subscription.cancel();
        controller.add(_dto(taskId: 'after-cancel'));
        await pumpEventQueue();
        expect(received, hasLength(3));
        await controller.close();
      },
    );

    test(
      'upstream errors propagate to the listener for feed-level recovery',
      () async {
        final FfiCoreEventsSource source = FfiCoreEventsSource(
          subscribe: () => Stream<rust.CoreEventDto>.error(StateError('boom')),
        );
        await expectLater(source.watch(), emitsError(isA<StateError>()));
      },
    );
  });

  group('FakeCoreEventsSource', () {
    test(
      'tracks subscribe/cancel and reconnects on a fresh controller after done',
      () async {
        final FakeCoreEventsSource source = FakeCoreEventsSource();
        final List<CoreEvent> received = <CoreEvent>[];
        final List<Object> errors = <Object>[];
        final StreamSubscription<CoreEvent> first = source.watch().listen(
          received.add,
          onError: errors.add,
        );
        expect(source.watchCalls, 1);
        expect(source.isSubscribed, isTrue);
        source.emit(_downloadProgress(seq: 4));
        await pumpEventQueue();
        expect(received.single.seq, 4);

        source.emitError(StateError('stream failed'));
        await pumpEventQueue();
        expect(errors.single, isA<StateError>());
        await first.cancel();
        final StreamSubscription<CoreEvent> second = source.watch().listen(
          received.add,
        );
        expect(source.watchCalls, 2);
        expect(source.isSubscribed, isTrue);
        source.emit(_downloadProgress(seq: 5));
        await pumpEventQueue();
        expect(received.map((CoreEvent e) => e.seq), <int>[4, 5]);

        source.emitDone();
        await pumpEventQueue();
        expect(source.isSubscribed, isFalse);
        await second.cancel();
        source.dispose();
        expect(source.isDisposed, isTrue);
        expect(source.watchCalls, 2); // dispose does not subscribe
        final Stream<CoreEvent> closed = source.watch();
        expect(await closed.isEmpty, isTrue);
      },
    );
  });

  group('CoreEventsFeed', () {
    testWidgets(
      'forwards events, drops heartbeats defensively, reconnects after error and emits a resync signal',
      (tester) async {
        final FakeCoreEventsSource source = FakeCoreEventsSource();
        addTearDown(source.dispose);
        final CoreEventsFeed feed = CoreEventsFeed(
          source: source,
          reconnectDelay: const Duration(milliseconds: 100),
        );
        addTearDown(feed.dispose);
        final List<CoreEvent> received = <CoreEvent>[];
        final StreamSubscription<CoreEvent> subscription = feed.events.listen(
          received.add,
        );
        addTearDown(subscription.cancel);

        expect(source.isSubscribed, isTrue);
        expect(source.watchCalls, 1);
        expect(feed.currentStatus.isConnected, isTrue);

        source.emit(_downloadProgress(seq: 5));
        source.emit(
          const CoreEvent(
            seq: 6,
            category: 'core',
            eventType: 'heartbeat',
            taskId: '',
            isActive: false,
            payloadJson: '{}',
          ),
        );
        await tester.pump();
        expect(received.map((CoreEvent e) => e.eventType), <String>[
          'progress',
        ]);

        source.emitError(StateError('upstream down'));
        await tester.pump();
        expect(
          feed.currentStatus.state,
          CoreEventsConnectionState.reconnecting,
        );
        expect(feed.currentStatus.lastError, isA<StateError>());
        expect(feed.currentStatus.reconnectAttempts, 1);
        expect(source.isSubscribed, isFalse);
        expect(source.cancelCalls, 1);

        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump();
        expect(source.watchCalls, 2);
        expect(source.isSubscribed, isTrue);
        expect(feed.currentStatus.isConnected, isTrue);
        expect(feed.currentStatus.lastError, isNull);
        expect(feed.currentStatus.reconnectAttempts, 1);
        expect(received.where((CoreEvent e) => e.isResync), hasLength(1));
        expect(received.last.eventType, 'resync');

        // The same subscriber keeps receiving events after the reconnect.
        source.emit(
          const CoreEvent(
            seq: 7,
            category: 'upload',
            eventType: 'completed',
            taskId: 'up-1',
            isActive: false,
            payloadJson: '{}',
          ),
        );
        await tester.pump();
        expect(received.last.taskId, 'up-1');

        feed.dispose();
        await tester.pump();
        expect(feed.currentStatus.state, CoreEventsConnectionState.disposed);
        expect(source.isSubscribed, isFalse);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'dispose cancels a pending reconnect timer and ignores later events',
      (tester) async {
        final FakeCoreEventsSource source = FakeCoreEventsSource();
        addTearDown(source.dispose);
        final CoreEventsFeed feed = CoreEventsFeed(
          source: source,
          reconnectDelay: const Duration(milliseconds: 100),
        );
        final List<CoreEvent> received = <CoreEvent>[];
        final StreamSubscription<CoreEvent> subscription = feed.events.listen(
          received.add,
        );
        addTearDown(subscription.cancel);

        source.emitError(StateError('down'));
        await tester.pump();
        expect(
          feed.currentStatus.state,
          CoreEventsConnectionState.reconnecting,
        );
        expect(source.cancelCalls, 1);

        feed.dispose();
        await tester.pump();
        expect(feed.currentStatus.state, CoreEventsConnectionState.disposed);
        expect(source.isSubscribed, isFalse);
        expect(source.cancelCalls, 1);

        // The pending reconnect timer was cancelled; no new subscription and
        // no events leak after disposal.
        await tester.pump(const Duration(milliseconds: 300));
        expect(source.watchCalls, 1);
        source.emit(_downloadProgress(seq: 99));
        await tester.pump();
        expect(received, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'a synchronous watch() failure is recorded and recovers on the retry timer',
      (tester) async {
        final _ThrowOnceSource source = _ThrowOnceSource();
        addTearDown(source.dispose);
        final CoreEventsFeed feed = CoreEventsFeed(
          source: source,
          reconnectDelay: const Duration(milliseconds: 60),
        );
        addTearDown(feed.dispose);
        final List<CoreEvent> received = <CoreEvent>[];
        final StreamSubscription<CoreEvent> subscription = feed.events.listen(
          received.add,
        );
        addTearDown(subscription.cancel);

        // Construction did not throw; the failed attempt is in the status.
        expect(source.watchCalls, 1);
        expect(
          feed.currentStatus.state,
          CoreEventsConnectionState.reconnecting,
        );
        expect(feed.currentStatus.lastError, isA<StateError>());
        expect(feed.currentStatus.reconnectAttempts, 1);

        await tester.pump(const Duration(milliseconds: 60));
        await tester.pump();
        expect(source.watchCalls, 2);
        expect(feed.currentStatus.isConnected, isTrue);
        expect(received.where((CoreEvent e) => e.isResync), hasLength(1));

        source.controller.add(_downloadProgress(seq: 11));
        await tester.pump();
        expect(received.last.seq, 11);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'normal stream completion reconnects too, and manual reconnectNow bypasses the delay',
      (tester) async {
        final FakeCoreEventsSource source = FakeCoreEventsSource();
        addTearDown(source.dispose);
        final CoreEventsFeed feed = CoreEventsFeed(
          source: source,
          reconnectDelay: const Duration(milliseconds: 100),
        );
        addTearDown(feed.dispose);
        final List<CoreEvent> received = <CoreEvent>[];
        final StreamSubscription<CoreEvent> subscription = feed.events.listen(
          received.add,
        );
        addTearDown(subscription.cancel);

        source.emitDone();
        await tester.pump();
        expect(
          feed.currentStatus.state,
          CoreEventsConnectionState.reconnecting,
        );
        expect(feed.currentStatus.reconnectAttempts, 1);

        // Manual reconnect starts immediately and cancels the pending timer.
        feed.reconnectNow();
        await tester.pump();
        expect(source.watchCalls, 2);
        expect(source.isSubscribed, isTrue);
        expect(feed.currentStatus.isConnected, isTrue);
        expect(feed.currentStatus.reconnectAttempts, 2);
        expect(received.where((CoreEvent e) => e.isResync), hasLength(1));

        await tester.pump(const Duration(milliseconds: 300));
        expect(source.watchCalls, 2);
        source.emit(_downloadProgress(seq: 12));
        await tester.pump();
        expect(received.last.seq, 12);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'null source leaves the feed disabled with no events or timers',
      (tester) async {
        final CoreEventsFeed feed = CoreEventsFeed(source: null);
        addTearDown(feed.dispose);
        final List<CoreEvent> received = <CoreEvent>[];
        final StreamSubscription<CoreEvent> subscription = feed.events.listen(
          received.add,
        );
        addTearDown(subscription.cancel);
        expect(feed.currentStatus.state, CoreEventsConnectionState.disabled);
        await tester.pump(const Duration(seconds: 5));
        expect(received, isEmpty);
        feed.dispose();
        expect(feed.currentStatus.state, CoreEventsConnectionState.disposed);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
