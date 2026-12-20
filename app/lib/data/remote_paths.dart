/// Pure helpers for remote (cloud) paths and local upload source paths.
library;

/// Normalises a remote path: forward slashes, leading `/`, no duplicate
/// separators and no trailing slash (except `/` itself).
String normalizeRemotePath(String path) {
  final String raw = path.trim().replaceAll(r'\', '/');
  final List<String> segments = raw
      .split('/')
      .where((String segment) => segment.isNotEmpty)
      .toList(growable: false);
  return segments.isEmpty ? '/' : '/${segments.join('/')}';
}

/// Parent directory of [path]; the root is its own parent.
String remoteParentPath(String path) {
  final String normalized = normalizeRemotePath(path);
  if (normalized == '/') return '/';
  final int slash = normalized.lastIndexOf('/');
  return slash <= 0 ? '/' : normalized.substring(0, slash);
}

/// Joins a remote directory and a single child name without doubling slashes.
String remoteChildPath(String parentPath, String name) {
  final String parent = normalizeRemotePath(parentPath);
  final String child = name.trim();
  if (child.isEmpty) return parent;
  return parent == '/' ? '/$child' : '$parent/$child';
}

/// Extracts the final file / folder name from a local path.
///
/// Handles both Windows (`\`) and POSIX (`/`) separators regardless of the
/// host platform, ignores trailing separators and trims surrounding spaces.
/// A bare Windows drive root (`C:\`) yields its drive letter (`C`); an empty
/// path or a POSIX root (`/`) yields an empty string.
String localBaseName(String localPath) {
  final String trimmed = localPath.trim();
  if (trimmed.isEmpty) return '';
  final List<String> parts = trimmed.split(RegExp(r'[\\/]'));
  for (int i = parts.length - 1; i >= 0; i--) {
    final String part = parts[i].trim();
    if (part.isEmpty) continue;
    if (RegExp(r'^[A-Za-z]:$').hasMatch(part)) {
      return part.substring(0, 1);
    }
    return part;
  }
  return '';
}
