import '../../data/models.dart';
import '../../data/remote_paths.dart';

/// Builds de-duplicated absolute netdisk paths for the selected entries.
///
/// `entry.location` is the remote parent directory (current folder for
/// directory listings, each result's parent for searches); joining it with
/// `entry.name` through [remoteChildPath] keeps root paths single-slashed
/// (`/name`) and avoids `//`.
List<String> buildSharePathsForEntries(Iterable<FileEntry> entries) {
  final List<String> paths = <String>[];
  final Set<String> seen = <String>{};
  for (final FileEntry entry in entries) {
    final String name = entry.name.trim();
    final String path;
    if (name.isEmpty) {
      path = normalizeRemotePath(entry.path);
      if (path == '/') continue;
    } else {
      final String parent = entry.location.trim().isEmpty
          ? remoteParentPath(entry.path)
          : entry.location;
      path = remoteChildPath(parent, name);
    }
    if (seen.add(path)) paths.add(path);
  }
  return List<String>.unmodifiable(paths);
}
