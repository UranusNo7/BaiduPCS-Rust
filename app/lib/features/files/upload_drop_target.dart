import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Callbacks exposed by an upload drop region.
typedef UploadDropCallbacks = ({
  void Function() onDragEntered,
  void Function() onDragExited,
  void Function(List<String> paths) onDrop,
});

/// Wraps [child] in a region that accepts local files/folders dragged from the
/// desktop. The default implementation uses `desktop_drop` (`DropTarget`);
/// widget tests override [uploadDropTargetBuilderProvider] with a fake that
/// captures [callbacks] and invokes them directly, so no platform channel is
/// touched.
typedef UploadDropTargetBuilder =
    Widget Function(Widget child, UploadDropCallbacks callbacks);

/// Production builder backed by `desktop_drop`. The plugin's `DropTarget`
/// reports the drag position/callbacks; only local paths are forwarded.
Widget buildDesktopUploadDropTarget(
  Widget child,
  UploadDropCallbacks callbacks,
) {
  return DropTarget(
    onDragEntered: (DropEventDetails _) => callbacks.onDragEntered(),
    onDragExited: (DropEventDetails _) => callbacks.onDragExited(),
    onDragDone: (DropDoneDetails details) {
      final List<String> paths = <String>[
        for (final DropItem item in details.files)
          if (item.path.trim().isNotEmpty) item.path,
      ];
      callbacks.onDrop(paths);
    },
    child: child,
  );
}

/// Injectable drop-region builder. Defaults to the native `desktop_drop`
/// target; tests override it with a fake.
final uploadDropTargetBuilderProvider = Provider<UploadDropTargetBuilder>(
  (Ref ref) => buildDesktopUploadDropTarget,
);

/// How a dropped local path is classified for upload.
enum DroppedPathKind { file, directory }

/// Classifies a dropped local path as a file, a directory, or neither.
///
/// Production uses [FileSystemDroppedPathClassifier]; tests inject a fake so
/// synthetic paths do not need to exist on disk.
abstract interface class DroppedPathClassifier {
  Future<DroppedPathKind?> classify(String path);
}

/// Default classifier using the local filesystem. Inaccessible, vanished or
/// non-file entries return `null` and are ignored by the drop handler.
class FileSystemDroppedPathClassifier implements DroppedPathClassifier {
  const FileSystemDroppedPathClassifier();

  @override
  Future<DroppedPathKind?> classify(String path) async {
    try {
      if (await FileSystemEntity.isDirectory(path)) {
        return DroppedPathKind.directory;
      }
      if (await FileSystemEntity.isFile(path)) {
        return DroppedPathKind.file;
      }
    } catch (_) {
      // Unreadable/invalid path: ignore it safely.
    }
    return null;
  }
}

final droppedPathClassifierProvider = Provider<DroppedPathClassifier>(
  (Ref ref) => const FileSystemDroppedPathClassifier(),
);
