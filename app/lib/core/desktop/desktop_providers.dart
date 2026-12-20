import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'desktop_shell_controller.dart';

/// Desktop shell controller for the current process.
///
/// `null` by default (Android, web and the widget-test environment), which
/// hides the desktop section in Settings and keeps every test free of native
/// platform channels. `main()` overrides it only during a real Windows desktop
/// launch after single-instance/window/tray initialization succeeded; tests
/// override it with a controller wired to a fake `DesktopPlatform`.
final desktopShellControllerProvider = Provider<DesktopShellController?>(
  (Ref ref) => null,
);
