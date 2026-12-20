import 'package:baidupcs_app/src/rust/api/core_api.dart' as rust;

import '../core_events.dart';
import 'ffi_mappers.dart';

/// Signature of the generated `subscribeCoreEvents` function, injectable for
/// pure unit tests (no native library required).
typedef SubscribeCoreEventsCall = Stream<rust.CoreEventDto> Function();

/// Maps a generated `CoreEventDto` to the normalised [CoreEvent].
///
/// * Heartbeats (`core/heartbeat`) return `null` — they never leak upstream.
/// * `seq` is clamped into a safe Dart `int` (`bigIntToSafeInt`); lagged events
///   carry `seq=0`.
/// * Unknown categories / event types and malformed payloads are preserved as
///   plain data without throwing (consumers ignore what they do not handle).
CoreEvent? mapCoreEventDto(rust.CoreEventDto dto) {
  final CoreEvent event = CoreEvent(
    seq: bigIntToSafeInt(dto.seq),
    category: dto.category.trim(),
    eventType: dto.eventType.trim(),
    taskId: dto.taskId,
    isActive: dto.isActive,
    payloadJson: dto.payloadJson,
  );
  if (event.isHeartbeat) return null;
  return event;
}

/// Event bridge over the generated `subscribeCoreEvents()` stream.
///
/// Mapping and heartbeat filtering live here; [CoreEventsFeed] adds shared
/// broadcast, reconnection and resync semantics on top.
class FfiCoreEventsSource implements CoreEventsSource {
  const FfiCoreEventsSource({this.subscribe = rust.subscribeCoreEvents});

  final SubscribeCoreEventsCall subscribe;

  @override
  Stream<CoreEvent> watch() {
    return subscribe()
        .map<CoreEvent?>(mapCoreEventDto)
        .where((CoreEvent? event) => event != null)
        .cast<CoreEvent>();
  }
}
