import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Platform boundary for choosing local upload sources.
///
/// The Files page only talks to this interface; widget tests inject a fake
/// via [uploadFilePickerProvider] so no native file dialog is opened.
abstract interface class UploadFilePicker {
  /// Opens a multi-select file dialog. Returns absolute local file paths in
  /// selection order, or an empty list when the user cancels.
  Future<List<String>> pickFiles();

  /// Opens a folder picker. Returns the absolute local directory path, or
  /// `null` when cancelled.
  Future<String?> pickFolder();
}

/// Production picker backed by the `file_picker` plugin.
class SystemUploadFilePicker implements UploadFilePicker {
  const SystemUploadFilePicker();

  @override
  Future<List<String>> pickFiles() async {
    final List<PlatformFile> files = await FilePicker.pickFiles(
      type: FileType.any,
    );
    return <String>[
      for (final PlatformFile file in files)
        if (file.path != null && file.path!.trim().isNotEmpty) file.path!,
    ];
  }

  @override
  Future<String?> pickFolder() async {
    final Uri? uri = await FilePicker.pickDirectory();
    if (uri == null) return null;
    if (uri.scheme == 'file') return uri.toFilePath();
    // Android SAF returns a `content://` tree URI. Core's recursive folder
    // scanner currently expects a filesystem path, so pass the URI through and
    // let the scan error surface to the user (documented limitation).
    return uri.toString();
  }
}

final uploadFilePickerProvider = Provider<UploadFilePicker>(
  (Ref ref) => const SystemUploadFilePicker(),
);
