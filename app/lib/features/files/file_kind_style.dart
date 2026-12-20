import 'package:flutter/material.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_palette.dart';
import '../../data/models.dart';

/// Visual identity for each file kind: icon + tone, tuned for light and dark.
class FileKindStyle {
  const FileKindStyle({required this.icon, required this.color});

  final IconData icon;
  final Color color;
}

const Color _folderTone = Color(0xFFE9962B);
const Color _pdfTone = Color(0xFFE5484D);
const Color _documentTone = Color(0xFF2F6FEB);
const Color _presentationTone = Color(0xFFE8732C);
const Color _spreadsheetTone = Color(0xFF128A5B);
const Color _imageTone = Color(0xFF8B5CF6);
const Color _videoTone = Color(0xFFE0447C);
const Color _audioTone = Color(0xFF0E9F8A);
const Color _archiveTone = Color(0xFFC28A1A);
const Color _otherTone = Color(0xFF64748B);

FileKindStyle fileKindStyle(FileKind kind, {required bool dark}) {
  final (IconData icon, Color tone) = switch (kind) {
    FileKind.folder => (Icons.folder_rounded, _folderTone),
    FileKind.pdf => (Icons.picture_as_pdf_rounded, _pdfTone),
    FileKind.document => (Icons.description_rounded, _documentTone),
    FileKind.presentation => (Icons.slideshow_rounded, _presentationTone),
    FileKind.spreadsheet => (Icons.table_chart_rounded, _spreadsheetTone),
    FileKind.image => (Icons.image_rounded, _imageTone),
    FileKind.video => (Icons.movie_rounded, _videoTone),
    FileKind.audio => (Icons.audiotrack_rounded, _audioTone),
    FileKind.archive => (Icons.folder_zip_rounded, _archiveTone),
    FileKind.other => (Icons.insert_drive_file_rounded, _otherTone),
  };
  return FileKindStyle(
    icon: icon,
    color: dark ? Color.lerp(tone, Colors.white, 0.26)! : tone,
  );
}

String fileKindLabel(FileKind kind, AppStrings s) => switch (kind) {
  FileKind.folder => s.kindFolder,
  FileKind.pdf => s.kindPdf,
  FileKind.document => s.kindDocument,
  FileKind.presentation => s.kindPresentation,
  FileKind.spreadsheet => s.kindSpreadsheet,
  FileKind.image => s.kindImage,
  FileKind.video => s.kindVideo,
  FileKind.audio => s.kindAudio,
  FileKind.archive => s.kindArchive,
  FileKind.other => s.kindOther,
};

/// Tinted rounded-square badge used in lists, details and overviews.
class KindBadge extends StatelessWidget {
  const KindBadge({super.key, required this.kind, this.size = 36});

  final FileKind kind;
  final double size;

  @override
  Widget build(BuildContext context) {
    final bool dark = context.isDark;
    final FileKindStyle style = fileKindStyle(kind, dark: dark);
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: style.color.withValues(alpha: dark ? 0.20 : 0.11),
        borderRadius: BorderRadius.circular(size * 0.29),
      ),
      child: Icon(style.icon, size: size * 0.52, color: style.color),
    );
  }
}
