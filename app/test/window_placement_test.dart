import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Offset, Rect, Size;

import 'package:baidupcs_app/core/desktop/window_state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

const Rect _primary = Rect.fromLTWH(0, 0, 1920, 1040);
const Rect _secondaryLeft = Rect.fromLTWH(-1920, 0, 1920, 1040);

void main() {
  group('resolveWindowPlacement', () {
    test('first launch uses 1280x820 centered on the primary work area', () {
      final WindowLaunchPlacement placement = resolveWindowPlacement(
        saved: null,
        workAreas: const <Rect>[_primary],
      );
      expect(placement.size, const Size(1280, 820));
      expect(placement.position, const Offset(320, 110));
      expect(placement.maximized, isFalse);
    });

    test('restores a valid saved rectangle and the maximized flag', () {
      const DesktopWindowState saved = DesktopWindowState(
        normalBounds: WindowBounds(
          left: 100,
          top: 90,
          width: 1300,
          height: 860,
        ),
        maximized: true,
      );
      final WindowLaunchPlacement placement = resolveWindowPlacement(
        saved: saved,
        workAreas: const <Rect>[_primary],
      );
      expect(placement.size, const Size(1300, 860));
      expect(placement.position, const Offset(100, 90));
      expect(placement.maximized, isTrue);
    });

    test('clamps a partly off-screen saved window into its display', () {
      const DesktopWindowState saved = DesktopWindowState(
        normalBounds: WindowBounds(
          left: 1500,
          top: 200,
          width: 1200,
          height: 800,
        ),
      );
      final WindowLaunchPlacement placement = resolveWindowPlacement(
        saved: saved,
        workAreas: const <Rect>[_primary],
      );
      expect(placement.size, const Size(1200, 800));
      expect(placement.position, const Offset(720, 200));
    });

    test('raises a saved window smaller than the minimum size', () {
      const DesktopWindowState saved = DesktopWindowState(
        normalBounds: WindowBounds(
          left: 100,
          top: 100,
          width: 400,
          height: 300,
        ),
      );
      final WindowLaunchPlacement placement = resolveWindowPlacement(
        saved: saved,
        workAreas: const <Rect>[_primary],
      );
      expect(placement.size, kMinimumWindowSize);
      expect(placement.position, const Offset(100, 100));
    });

    test('clamps a saved window larger than its work area', () {
      const DesktopWindowState saved = DesktopWindowState(
        normalBounds: WindowBounds(
          left: -50,
          top: -20,
          width: 3000,
          height: 2200,
        ),
      );
      final WindowLaunchPlacement placement = resolveWindowPlacement(
        saved: saved,
        workAreas: const <Rect>[_primary],
      );
      expect(placement.size, const Size(1920, 1040));
      expect(placement.position, Offset.zero);
    });

    test('restores a window remembered on the secondary display', () {
      const DesktopWindowState saved = DesktopWindowState(
        normalBounds: WindowBounds(
          left: -1200,
          top: 40,
          width: 1100,
          height: 760,
        ),
      );
      final WindowLaunchPlacement placement = resolveWindowPlacement(
        saved: saved,
        workAreas: const <Rect>[_primary, _secondaryLeft],
      );
      expect(placement.size, const Size(1100, 760));
      expect(placement.position, const Offset(-1200, 40));
    });

    test(
      'clamps a window straddling two displays into the one it fills most',
      () {
        const DesktopWindowState saved = DesktopWindowState(
          normalBounds: WindowBounds(
            left: -1900,
            top: 100,
            width: 2000,
            height: 900,
          ),
        );
        final WindowLaunchPlacement placement = resolveWindowPlacement(
          saved: saved,
          workAreas: const <Rect>[_primary, _secondaryLeft],
        );
        expect(placement.size, const Size(1920, 900));
        expect(placement.position, const Offset(-1920, 100));
      },
    );

    test(
      'falls back to the centered default for completely off-screen bounds',
      () {
        const DesktopWindowState saved = DesktopWindowState(
          normalBounds: WindowBounds(
            left: 4000,
            top: 3000,
            width: 1280,
            height: 820,
          ),
        );
        final WindowLaunchPlacement placement = resolveWindowPlacement(
          saved: saved,
          workAreas: const <Rect>[_primary],
        );
        expect(placement.size, const Size(1280, 820));
        expect(placement.position, const Offset(320, 110));
      },
    );

    test('falls back when the display the window was saved on is gone', () {
      const DesktopWindowState saved = DesktopWindowState(
        normalBounds: WindowBounds(
          left: -1200,
          top: 40,
          width: 1100,
          height: 760,
        ),
      );
      final WindowLaunchPlacement placement = resolveWindowPlacement(
        saved: saved,
        workAreas: const <Rect>[_primary],
      );
      expect(placement.size, const Size(1280, 820));
      expect(placement.position, const Offset(320, 110));
    });

    test(
      'falls back when only a tiny sliver of the window would be visible',
      () {
        const DesktopWindowState saved = DesktopWindowState(
          normalBounds: WindowBounds(
            left: -1240,
            top: 100,
            width: 1280,
            height: 820,
          ),
        );
        final WindowLaunchPlacement placement = resolveWindowPlacement(
          saved: saved,
          workAreas: const <Rect>[_primary],
        );
        expect(placement.size, const Size(1280, 820));
        expect(placement.position, const Offset(320, 110));
      },
    );

    test('keeps the maximized flag when the saved bounds are unusable', () {
      const DesktopWindowState saved = DesktopWindowState(
        normalBounds: WindowBounds(
          left: 5000,
          top: 5000,
          width: 1280,
          height: 820,
        ),
        maximized: true,
      );
      final WindowLaunchPlacement placement = resolveWindowPlacement(
        saved: saved,
        workAreas: const <Rect>[_primary],
      );
      expect(placement.size, const Size(1280, 820));
      expect(placement.position, const Offset(320, 110));
      expect(placement.maximized, isTrue);
    });

    test(
      'maximized state without normal bounds still centers the default size',
      () {
        final WindowLaunchPlacement placement = resolveWindowPlacement(
          saved: const DesktopWindowState(maximized: true),
          workAreas: const <Rect>[_primary],
        );
        expect(placement.size, const Size(1280, 820));
        expect(placement.position, const Offset(320, 110));
        expect(placement.maximized, isTrue);
      },
    );

    test('fits the default window into a smaller work area', () {
      final WindowLaunchPlacement placement = resolveWindowPlacement(
        saved: null,
        workAreas: const <Rect>[Rect.fromLTWH(0, 0, 1366, 728)],
      );
      expect(placement.size, const Size(1280, 728));
      expect(placement.position, const Offset(43, 0));
      expect(placement.maximized, isFalse);
    });

    test('minimum size wins on a display smaller than the minimum', () {
      final WindowLaunchPlacement placement = resolveWindowPlacement(
        saved: null,
        workAreas: const <Rect>[Rect.fromLTWH(0, 0, 800, 600)],
      );
      expect(placement.size, kMinimumWindowSize);
      expect(placement.position, Offset.zero);
    });

    test('centers on the primary work area even when other displays exist', () {
      final WindowLaunchPlacement placement = resolveWindowPlacement(
        saved: null,
        workAreas: const <Rect>[_primary, _secondaryLeft],
      );
      expect(placement.position, const Offset(320, 110));
    });

    test(
      'without display information keeps the size and delegates centering',
      () {
        final WindowLaunchPlacement fresh = resolveWindowPlacement(
          saved: null,
          workAreas: const <Rect>[],
        );
        expect(fresh.size, const Size(1280, 820));
        expect(fresh.position, isNull);
        expect(fresh.maximized, isFalse);

        final WindowLaunchPlacement restored = resolveWindowPlacement(
          saved: const DesktopWindowState(
            normalBounds: WindowBounds(
              left: 100,
              top: 90,
              width: 1400,
              height: 900,
            ),
            maximized: true,
          ),
          workAreas: const <Rect>[],
        );
        expect(restored.size, const Size(1400, 900));
        expect(restored.position, isNull);
        expect(restored.maximized, isTrue);

        final WindowLaunchPlacement tiny = resolveWindowPlacement(
          saved: const DesktopWindowState(
            normalBounds: WindowBounds(
              left: 0,
              top: 0,
              width: 500,
              height: 300,
            ),
          ),
          workAreas: const <Rect>[],
        );
        expect(tiny.size, kMinimumWindowSize);
        expect(tiny.position, isNull);
      },
    );

    test('ignores zero-sized display rectangles', () {
      final WindowLaunchPlacement placement = resolveWindowPlacement(
        saved: null,
        workAreas: const <Rect>[Rect.zero, _primary],
      );
      expect(placement.position, const Offset(320, 110));
      expect(
        resolveWindowPlacement(
          saved: null,
          workAreas: const <Rect>[Rect.zero],
        ).position,
        isNull,
      );
    });
  });

  group('window state serialization', () {
    test('WindowBounds.tryParse rejects invalid payloads', () {
      expect(WindowBounds.tryParse(null), isNull);
      expect(WindowBounds.tryParse('nope'), isNull);
      expect(
        WindowBounds.tryParse(<String, Object?>{
          'left': 0,
          'top': 0,
          'width': 0,
          'height': 100,
        }),
        isNull,
      );
      expect(
        WindowBounds.tryParse(<String, Object?>{
          'left': double.nan,
          'top': 0,
          'width': 100,
          'height': 100,
        }),
        isNull,
      );
      expect(
        WindowBounds.tryParse(<String, Object?>{
          'left': '0',
          'top': 0,
          'width': 100,
          'height': 100,
        }),
        isNull,
      );
      expect(
        WindowBounds.tryParse(<String, Object?>{
          'left': 1,
          'top': 2,
          'width': 300.5,
          'height': 400,
        }),
        const WindowBounds(left: 1, top: 2, width: 300.5, height: 400),
      );
    });

    test('DesktopWindowState JSON round-trip', () {
      const DesktopWindowState state = DesktopWindowState(
        normalBounds: WindowBounds(left: 10, top: 20, width: 1280, height: 820),
        maximized: true,
      );
      final Map<String, Object?> json = state.toJson();
      expect(json['version'], 1);
      final Object? decoded = jsonDecode(jsonEncode(json));
      expect(decoded, isA<Map<String, dynamic>>());
      expect(
        DesktopWindowState.fromJson(decoded! as Map<String, dynamic>),
        state,
      );
    });

    test('DesktopWindowState.fromJson tolerates corrupt fields', () {
      final DesktopWindowState state = DesktopWindowState.fromJson(
        <String, dynamic>{'normalBounds': 'bad', 'maximized': 'yes'},
      );
      expect(state, const DesktopWindowState());
    });
  });

  group('WindowStateStore', () {
    test('InMemoryWindowStateStore records saves', () async {
      final InMemoryWindowStateStore store = InMemoryWindowStateStore();
      expect(await store.load(), isNull);
      const DesktopWindowState state = DesktopWindowState(
        normalBounds: WindowBounds(left: 1, top: 2, width: 1000, height: 700),
      );
      await store.save(state);
      expect(store.value, state);
      expect(store.saved, <DesktopWindowState>[state]);
      expect(await store.load(), state);
    });

    test('FileWindowStateStore round-trips through a JSON file', () async {
      final Directory dir = await Directory.systemTemp.createTemp(
        'baidupcs_window_state_',
      );
      addTearDown(() async {
        if (await dir.exists()) await dir.delete(recursive: true);
      });
      final FileWindowStateStore store = FileWindowStateStore(
        directoryProvider: () async => dir,
      );
      expect(await store.load(), isNull);

      const DesktopWindowState state = DesktopWindowState(
        normalBounds: WindowBounds(left: 12, top: 34, width: 1100, height: 720),
        maximized: true,
      );
      await store.save(state);

      final File file = File(p.join(dir.path, 'window_state.json'));
      expect(await file.exists(), isTrue);
      final Map<String, dynamic> raw =
          jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      expect(raw['maximized'], isTrue);
      expect((raw['normalBounds']! as Map<String, dynamic>)['left'], 12);
      expect(await store.load(), state);
    });

    test('FileWindowStateStore tolerates missing/corrupt files', () async {
      final Directory dir = await Directory.systemTemp.createTemp(
        'baidupcs_window_state_',
      );
      addTearDown(() async {
        if (await dir.exists()) await dir.delete(recursive: true);
      });
      final FileWindowStateStore store = FileWindowStateStore(
        directoryProvider: () async => dir,
      );
      final File file = File(p.join(dir.path, 'window_state.json'));

      await file.writeAsString('{not json');
      expect(await store.load(), isNull);

      await file.writeAsString(
        jsonEncode(<String, Object?>{
          'normalBounds': <String, Object?>{'left': 'oops'},
          'maximized': true,
        }),
      );
      expect(await store.load(), const DesktopWindowState(maximized: true));

      await file.writeAsString(jsonEncode(<String>['not', 'a', 'map']));
      expect(await store.load(), isNull);
    });

    test('FileWindowStateStore swallows directory failures', () async {
      final FileWindowStateStore store = FileWindowStateStore(
        directoryProvider: () async =>
            throw const FileSystemException('no app data directory'),
      );
      expect(await store.load(), isNull);
      await expectLater(
        store.save(
          const DesktopWindowState(
            normalBounds: WindowBounds(
              left: 0,
              top: 0,
              width: 1000,
              height: 700,
            ),
          ),
        ),
        completes,
      );
    });
  });
}
