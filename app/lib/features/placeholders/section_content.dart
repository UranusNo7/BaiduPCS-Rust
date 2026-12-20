import 'package:flutter/material.dart';

import '../../core/l10n/app_strings.dart';
import '../../app/shell/nav_destinations.dart';

/// Copy + visual identity for the automation domains that are represented by
/// a unified placeholder in Stage 3. Adding a real page later only requires
/// swapping the route builder; this content can be retired with it.
class SectionContent {
  const SectionContent({
    required this.section,
    required this.path,
    required this.icon,
    required this.lightColor,
    required this.darkColor,
  });

  final AppSection section;
  final String path;
  final IconData icon;
  final Color lightColor;
  final Color darkColor;

  Color color(bool dark) => dark ? darkColor : lightColor;

  String title(AppStrings s) => switch (section) {
    AppSection.shares => s.sharesTitle,
    AppSection.backup => s.backupTitle,
    AppSection.shareSync => s.shareSyncTitle,
    AppSection.offline => s.offlineTitle,
    _ => '',
  };

  String description(AppStrings s) => switch (section) {
    AppSection.shares => s.sharesDescription,
    AppSection.backup => s.backupDescription,
    AppSection.shareSync => s.shareSyncDescription,
    AppSection.offline => s.offlineDescription,
    _ => '',
  };

  List<String> bullets(AppStrings s) => switch (section) {
    AppSection.shares => <String>[
      s.sharesBullet1,
      s.sharesBullet2,
      s.sharesBullet3,
    ],
    AppSection.backup => <String>[
      s.backupBullet1,
      s.backupBullet2,
      s.backupBullet3,
    ],
    AppSection.shareSync => <String>[
      s.shareSyncBullet1,
      s.shareSyncBullet2,
      s.shareSyncBullet3,
    ],
    AppSection.offline => <String>[
      s.offlineBullet1,
      s.offlineBullet2,
      s.offlineBullet3,
    ],
    _ => const <String>[],
  };

  static const List<SectionContent> automation = <SectionContent>[
    SectionContent(
      section: AppSection.shares,
      path: '/shares',
      icon: Icons.folder_shared_rounded,
      lightColor: Color(0xFF1F5FE0),
      darkColor: Color(0xFF7BA8FF),
    ),
    SectionContent(
      section: AppSection.backup,
      path: '/backup',
      icon: Icons.backup_rounded,
      lightColor: Color(0xFF0C9384),
      darkColor: Color(0xFF5AD2C1),
    ),
    SectionContent(
      section: AppSection.shareSync,
      path: '/share-sync',
      icon: Icons.sync_rounded,
      lightColor: Color(0xFFC2710C),
      darkColor: Color(0xFFF3B553),
    ),
    SectionContent(
      section: AppSection.offline,
      path: '/offline',
      icon: Icons.download_for_offline_rounded,
      lightColor: Color(0xFF6B52D9),
      darkColor: Color(0xFFB3A6FF),
    ),
  ];

  static SectionContent of(AppSection section) {
    for (final SectionContent content in automation) {
      if (content.section == section) return content;
    }
    return automation.first;
  }
}
