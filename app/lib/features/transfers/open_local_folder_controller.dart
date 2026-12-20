import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/providers.dart';
import '../../data/system_repository.dart';

/// Cached host capability for revealing local files/folders in the system file
/// manager. Shared by all transfer cards (one host query, not per card).
///
/// - A failed query is treated as unsupported so transfer/background/upload
///   flows are never blocked and no page-level error banner appears; it only
///   hides the secondary open-folder action.
/// - The answer is a host constant (not account-scoped), so the provider is
///   not auto-disposed or invalidated per account; if [systemRepositoryProvider]
///   is replaced it rebuilds once for the new repository.
final openFolderCapabilityProvider = FutureProvider<OpenFolderCapability>((
  Ref ref,
) async {
  final SystemRepository repository = ref.watch(systemRepositoryProvider);
  try {
    return await repository.getOpenFolderCapability();
  } catch (_) {
    return const OpenFolderCapability(supported: false);
  }
});
