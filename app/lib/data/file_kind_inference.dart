import 'models.dart';

const Set<String> _pdfExtensions = <String>{'pdf'};

const Set<String> _documentExtensions = <String>{
  'doc',
  'docx',
  'md',
  'markdown',
  'txt',
  'rtf',
  'odt',
  'pages',
  'wps',
  'tex',
};

const Set<String> _presentationExtensions = <String>{
  'ppt',
  'pptx',
  'key',
  'odp',
  'dps',
};

const Set<String> _spreadsheetExtensions = <String>{
  'xls',
  'xlsx',
  'csv',
  'tsv',
  'ods',
  'numbers',
  'et',
};

const Set<String> _imageExtensions = <String>{
  'jpg',
  'jpeg',
  'png',
  'gif',
  'webp',
  'bmp',
  'heic',
  'heif',
  'tif',
  'tiff',
  'svg',
  'avif',
  'ico',
  'raw',
  'cr2',
  'nef',
};

const Set<String> _videoExtensions = <String>{
  'mp4',
  'mkv',
  'mov',
  'avi',
  'wmv',
  'flv',
  'webm',
  'm4v',
  'mpg',
  'mpeg',
  'rmvb',
  'rm',
  '3gp',
};

const Set<String> _audioExtensions = <String>{
  'mp3',
  'wav',
  'flac',
  'aac',
  'm4a',
  'ogg',
  'oga',
  'wma',
  'ape',
  'opus',
  'aiff',
  'mid',
};

const Set<String> _archiveExtensions = <String>{
  'zip',
  'rar',
  '7z',
  'tar',
  'gz',
  'tgz',
  'bz2',
  'tbz2',
  'xz',
  'txz',
  'zst',
  'lz',
  'cab',
  'iso',
};

/// Infers a display [FileKind] from a file name.
///
/// Only the last extension is considered (`backup.tar.gz` → `archive`) and
/// matching is case-insensitive. Folders are handled by callers before this
/// is invoked; names without an extension (or dot-files such as `.gitignore`)
/// map to [FileKind.other].
FileKind inferFileKind(String fileName) {
  final int dot = fileName.lastIndexOf('.');
  if (dot <= 0 || dot == fileName.length - 1) return FileKind.other;
  final String extension = fileName.substring(dot + 1).toLowerCase();
  if (_pdfExtensions.contains(extension)) return FileKind.pdf;
  if (_documentExtensions.contains(extension)) return FileKind.document;
  if (_presentationExtensions.contains(extension)) return FileKind.presentation;
  if (_spreadsheetExtensions.contains(extension)) return FileKind.spreadsheet;
  if (_imageExtensions.contains(extension)) return FileKind.image;
  if (_videoExtensions.contains(extension)) return FileKind.video;
  if (_audioExtensions.contains(extension)) return FileKind.audio;
  if (_archiveExtensions.contains(extension)) return FileKind.archive;
  return FileKind.other;
}
