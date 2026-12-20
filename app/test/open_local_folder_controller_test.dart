import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/data/providers.dart';
import 'package:baidupcs_app/data/system_repository.dart';
import 'package:baidupcs_app/features/transfers/open_local_folder_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

class _SwitchableSystemRepository extends Notifier<SystemRepository> {
  _SwitchableSystemRepository(this.initial);

  final SystemRepository initial;

  @override
  SystemRepository build() => initial;

  void switchTo(SystemRepository repository) {
    state = repository;
  }
}

final NotifierProvider<_SwitchableSystemRepository, SystemRepository>
_switchableSystemRepositoryProvider =
    NotifierProvider<_SwitchableSystemRepository, SystemRepository>(
      () => throw StateError('test system repository not configured'),
    );

void main() {
  group('openFolderCapabilityProvider', () {
    test(
      'default injected repository is the unsupported fake (no FFI/desktop call)',
      () async {
        final ProviderContainer container = ProviderContainer();
        addTearDown(container.dispose);
        final SystemRepository repository = container.read(
          systemRepositoryProvider,
        );
        expect(repository, isA<FakeSystemRepository>());
        final OpenFolderCapability capability = await container.read(
          openFolderCapabilityProvider.future,
        );
        expect(capability.supported, isFalse);
        expect(capability.reason, isNull);
        expect((repository as FakeSystemRepository).capabilityCalls, 1);
        expect(repository.openCalls, 0);
      },
    );

    test(
      'queries once and caches shared capability for all cards; unsupported reason is preserved',
      () async {
        final FakeSystemRepository repository = FakeSystemRepository(
          supported: true,
          reason: null,
        );
        final ProviderContainer container = ProviderContainer(
          overrides: <Override>[
            systemRepositoryProvider.overrideWithValue(repository),
          ],
        );
        addTearDown(container.dispose);
        final OpenFolderCapability first = await container.read(
          openFolderCapabilityProvider.future,
        );
        expect(first.supported, isTrue);
        expect(first.reason, isNull);
        expect(repository.capabilityCalls, 1);

        // Repeated reads (as multiple cards/pages watch) reuse the cached value.
        final OpenFolderCapability second = await container.read(
          openFolderCapabilityProvider.future,
        );
        expect(second.supported, isTrue);
        expect(repository.capabilityCalls, 1);
        final AsyncValue<OpenFolderCapability> state = container.read(
          openFolderCapabilityProvider,
        );
        expect(state.hasValue, isTrue);
        expect(state.hasError, isFalse);
        expect(repository.openCalls, 0);

        repository.supported = false;
        repository.reason = 'Android 宿主不支持系统文件管理器';
        // The cached result remains until the repository dependency changes.
        expect(
          (await container.read(openFolderCapabilityProvider.future))
              .supported,
          isTrue,
        );
        expect(repository.capabilityCalls, 1);
      },
    );

    test(
      'capability failure is treated as unsupported (no AsyncError, no throw, one query)',
      () async {
        final FakeSystemRepository repository = FakeSystemRepository(
          supported: true,
          capabilityError: const CoreException(
            code: 'forbidden',
            message: '无桌面环境',
            retryable: false,
          ),
        );
        final ProviderContainer container = ProviderContainer(
          overrides: <Override>[
            systemRepositoryProvider.overrideWithValue(repository),
          ],
        );
        addTearDown(container.dispose);
        final OpenFolderCapability capability = await container.read(
          openFolderCapabilityProvider.future,
        );
        expect(capability.supported, isFalse);
        expect(capability.reason, isNull);
        expect(repository.capabilityCalls, 1);
        final AsyncValue<OpenFolderCapability> state = container.read(
          openFolderCapabilityProvider,
        );
        expect(state.hasValue, isTrue);
        expect(state.hasError, isFalse);
        expect(state.value?.supported, isFalse);
        expect(repository.openCalls, 0);
      },
    );

    test(
      'replacing the injected system repository rebuilds capability with the new host answer',
      () async {
        final FakeSystemRepository windows = FakeSystemRepository(
          supported: true,
        );
        final FakeSystemRepository android = FakeSystemRepository(
          supported: false,
          reason: 'Android 不支持',
        );
        final ProviderContainer container = ProviderContainer(
          overrides: <Override>[
            _switchableSystemRepositoryProvider.overrideWith(
              () => _SwitchableSystemRepository(windows),
            ),
            systemRepositoryProvider.overrideWith(
              (Ref ref) => ref.watch(_switchableSystemRepositoryProvider),
            ),
          ],
        );
        addTearDown(container.dispose);
        expect(
          (await container.read(openFolderCapabilityProvider.future)).supported,
          isTrue,
        );
        expect(windows.capabilityCalls, 1);

        container
            .read(_switchableSystemRepositoryProvider.notifier)
            .switchTo(android);
        await pumpEventQueue();
        final OpenFolderCapability updated = await container.read(
          openFolderCapabilityProvider.future,
        );
        expect(updated.supported, isFalse);
        expect(updated.reason, 'Android 不支持');
        expect(android.capabilityCalls, 1);
        expect(windows.capabilityCalls, 1);
      },
    );
  });
}
