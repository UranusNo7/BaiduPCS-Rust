import 'dart:async';
import 'dart:convert';

import 'package:baidupcs_app/core/desktop/desktop_notifications.dart';
import 'package:baidupcs_app/core/desktop/windows_local_notifications.dart';
import 'package:baidupcs_app/data/core_events.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:flutter_test/flutter_test.dart';

/// Builds a CoreEvent with the real `{category, event}` payload envelope.
/// `download`/`folder`/`upload`/`transfer`/`backup` inner objects are tagged by
/// `event_type`; `share_sync` inner objects are tagged by `type`.
CoreEvent _event(
  String category,
  String eventType, {
  Map<String, Object?> event = const <String, Object?>{},
  String taskId = 'task-1',
  int seq = 1,
  bool isActive = false,
  String? rawPayload,
}) {
  final Map<String, Object?> inner = <String, Object?>{
    if (category == 'share_sync')
      'type': eventType
    else
      'event_type': eventType,
    ...event,
  };
  return CoreEvent(
    seq: seq,
    category: category,
    eventType: eventType,
    taskId: taskId,
    isActive: isActive,
    payloadJson:
        rawPayload ??
        jsonEncode(<String, Object?>{'category': category, 'event': inner}),
  );
}

TransferTask _task({
  required String id,
  required String name,
  TransferKind kind = TransferKind.download,
}) {
  return TransferTask(
    id: id,
    name: name,
    kind: kind,
    status: TransferStatus.completed,
    bytesDone: 100,
    bytesTotal: 100,
    speedBytesPerSecond: 0,
    location: '/',
  );
}

TransferJob _job({required String id, String fileName = '资料合集'}) {
  return TransferJob(
    id: id,
    shareUrl: 'https://example.invalid/s/$id',
    savePath: '/转存',
    status: TransferJobStatus.completed,
    rawStatus: 'completed',
    fileName: fileName,
  );
}

class _FakeNotificationPlatform implements DesktopNotificationPlatform {
  final List<({String title, String body})> shown =
      <({String title, String body})>[];
  Object? error;
  Completer<void>? gate;

  @override
  Future<void> show({required String title, required String body}) async {
    shown.add((title: title, body: body));
    final Completer<void>? pending = gate;
    if (pending != null) await pending.future;
    final Object? failure = error;
    if (failure != null) throw failure;
  }
}

Future<void> _flush() async {
  for (int i = 0; i < 25; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  group('DesktopNotificationBuilder — downloads', () {
    test(
      'single-file download completed maps to 下载完成 with the resolved file name',
      () {
        final CoreEvent event = _event(
          'download',
          'completed',
          taskId: 'dl-1',
          event: <String, Object?>{
            'task_id': 'dl-1',
            'completed_at': 1700000000,
            'downloaded_size': 100,
            'total_size': 100,
            'group_id': null,
            'is_backup': false,
          },
        );
        final DesktopNotification notification = buildDesktopNotification(
          event,
          resolvedName: '电影.mp4',
        )!;
        expect(notification.title, '下载完成');
        expect(notification.body, '电影.mp4');
        expect(notification.category, 'download');
        expect(notification.eventType, 'completed');
        expect(notification.taskId, 'dl-1');
      },
    );

    test(
      'standalone download failure maps to 下载失败 and includes the error message',
      () {
        final DesktopNotification notification = buildDesktopNotification(
          _event(
            'download',
            'failed',
            taskId: 'dl-2',
            event: <String, Object?>{
              'task_id': 'dl-2',
              'error': '网络\n  超时，已重试 3 次',
              'group_id': null,
              'is_backup': false,
            },
          ),
          resolvedName: '电影.mp4',
        )!;
        expect(notification.title, '下载失败');
        expect(notification.body, '电影.mp4\n错误：网络 超时，已重试 3 次');
      },
    );

    test(
      'folder child download events (group_id set) never toast individually',
      () {
        for (final String type in <String>['completed', 'failed']) {
          expect(
            buildDesktopNotification(
              _event(
                'download',
                type,
                taskId: 'child-1',
                event: <String, Object?>{
                  'task_id': 'child-1',
                  'group_id': 'grp-folder-1',
                  'is_backup': false,
                  'error': 'child failed',
                },
              ),
            ),
            isNull,
            reason: 'folder child $type must be aggregated by the folder event',
          );
        }
        // An empty group_id is not a folder group; the task is still standalone.
        expect(
          buildDesktopNotification(
            _event(
              'download',
              'completed',
              taskId: 'dl-3',
              event: <String, Object?>{'group_id': '  ', 'is_backup': false},
            ),
            resolvedName: 'a.bin',
          )?.title,
          '下载完成',
        );
      },
    );

    test(
      'download/upload events marked is_backup are ignored (BackupEvent owns the run)',
      () {
        for (final String category in <String>['download', 'upload']) {
          for (final String type in <String>['completed', 'failed']) {
            expect(
              buildDesktopNotification(
                _event(
                  category,
                  type,
                  taskId: 'backup-child',
                  event: <String, Object?>{'is_backup': true, 'error': 'x'},
                ),
              ),
              isNull,
              reason:
                  '$category/$type with is_backup=true must not double-toast',
            );
            expect(
              buildDesktopNotification(
                _event(
                  category,
                  type,
                  taskId: 'normal-$category-$type',
                  event: <String, Object?>{'is_backup': false, 'error': 'x'},
                ),
                resolvedName: 'normal.bin',
              )?.title,
              isNotNull,
            );
          }
        }
      },
    );
  });

  group('DesktopNotificationBuilder — folders, uploads, transfers', () {
    test('folder download completed/failed have folder-specific titles', () {
      final DesktopNotification completed = buildDesktopNotification(
        _event(
          'folder',
          'completed',
          taskId: 'folder-1',
          event: <String, Object?>{'folder_id': 'folder-1', 'completed_at': 1},
        ),
        resolvedName: '照片合集',
      )!;
      expect(completed.title, '文件夹下载完成');
      expect(completed.body, '照片合集');

      final DesktopNotification failed = buildDesktopNotification(
        _event(
          'folder',
          'failed',
          taskId: 'folder-1',
          event: <String, Object?>{'folder_id': 'folder-1', 'error': '磁盘空间不足'},
        ),
        resolvedName: '照片合集',
      )!;
      expect(failed.title, '文件夹下载失败');
      expect(failed.body, '照片合集\n错误：磁盘空间不足');
    });

    test('scan_completed (an intermediate folder event) does not notify', () {
      expect(
        buildDesktopNotification(
          _event(
            'folder',
            'scan_completed',
            event: <String, Object?>{'folder_id': 'folder-1', 'total_files': 3},
          ),
        ),
        isNull,
      );
    });

    test('upload completed/failed map to 上传完成 / 上传失败', () {
      final DesktopNotification completed = buildDesktopNotification(
        _event(
          'upload',
          'completed',
          taskId: 'up-1',
          event: <String, Object?>{
            'task_id': 'up-1',
            'completed_at': 1,
            'is_rapid_upload': true,
            'is_backup': false,
          },
        ),
        resolvedName: '合同.pdf',
      )!;
      expect(completed.title, '上传完成');
      expect(completed.body, '合同.pdf');

      final DesktopNotification failed = buildDesktopNotification(
        _event(
          'upload',
          'failed',
          taskId: 'up-1',
          event: <String, Object?>{
            'task_id': 'up-1',
            'error': '上传分片失败',
            'is_backup': false,
          },
        ),
        resolvedName: '合同.pdf',
      )!;
      expect(failed.title, '上传失败');
      expect(failed.body, '合同.pdf\n错误：上传分片失败');
    });

    test('encrypt/decrypt completion milestones never notify', () {
      for (final String type in <String>[
        'encrypt_completed',
        'decrypt_completed',
      ]) {
        final String category = type == 'encrypt_completed'
            ? 'upload'
            : 'download';
        expect(
          buildDesktopNotification(
            _event(
              category,
              type,
              taskId: 't-1',
              event: <String, Object?>{'task_id': 't-1'},
            ),
          ),
          isNull,
          reason: '$category/$type is only an intermediate pipeline stage',
        );
      }
    });

    test('transfer completed/failed map to 转存完成 / 转存失败', () {
      final DesktopNotification completed = buildDesktopNotification(
        _event(
          'transfer',
          'completed',
          taskId: 'tr-1',
          event: <String, Object?>{'task_id': 'tr-1', 'completed_at': 1},
        ),
        resolvedName: '资料合集',
      )!;
      expect(completed.title, '转存完成');
      expect(completed.body, '资料合集');

      final DesktopNotification failed = buildDesktopNotification(
        _event(
          'transfer',
          'failed',
          taskId: 'tr-1',
          event: <String, Object?>{
            'task_id': 'tr-1',
            'error': '转存失败：空间不足',
            'error_type': 'insufficient_space',
          },
        ),
        resolvedName: '资料合集',
      )!;
      expect(failed.title, '转存失败');
      expect(failed.body, '资料合集\n错误：转存失败：空间不足');
    });
  });

  group('DesktopNotificationBuilder — auto backup and share sync', () {
    test('backup completed includes success/failure/skipped counts', () {
      final DesktopNotification notification = buildDesktopNotification(
        _event(
          'backup',
          'completed',
          taskId: 'bk-1',
          event: <String, Object?>{
            'task_id': 'bk-1',
            'completed_at': 1,
            'success_count': 3,
            'failed_count': 1,
            'skipped_count': 2,
          },
        ),
        resolvedName: '文档备份',
      )!;
      expect(notification.title, '自动备份完成');
      expect(notification.body, '文档备份\n成功 3 个，失败 1 个，跳过 2 个');
    });

    test(
      'backup completed without counters still notifies with just the name',
      () {
        final DesktopNotification notification = buildDesktopNotification(
          _event('backup', 'completed', taskId: 'bk-1'),
          resolvedName: '文档备份',
        )!;
        expect(notification.title, '自动备份完成');
        expect(notification.body, '文档备份');
      },
    );

    test(
      'backup completed with explicit zero success/failure is an empty round and is ignored',
      () {
        expect(
          buildDesktopNotification(
            _event(
              'backup',
              'completed',
              taskId: 'bk-1',
              event: <String, Object?>{
                'success_count': 0,
                'failed_count': 0,
                'skipped_count': 4,
              },
            ),
          ),
          isNull,
        );
        // The presence of failed files makes the round meaningful.
        expect(
          buildDesktopNotification(
            _event(
              'backup',
              'completed',
              taskId: 'bk-2',
              event: <String, Object?>{
                'success_count': 0,
                'failed_count': 1,
                'skipped_count': 0,
              },
            ),
            resolvedName: '文档备份',
          )?.title,
          '自动备份完成',
        );
      },
    );

    test('backup failed maps to 自动备份失败 with the error message', () {
      final DesktopNotification notification = buildDesktopNotification(
        _event(
          'backup',
          'failed',
          taskId: 'bk-9',
          event: <String, Object?>{'task_id': 'bk-9', 'error': '远端目录不可写'},
        ),
        resolvedName: '文档备份',
      )!;
      expect(notification.title, '自动备份失败');
      expect(notification.body, '文档备份\n错误：远端目录不可写');
    });

    test('backup cancelled/paused/resumed/file milestones never notify', () {
      for (final String type in <String>[
        'cancelled',
        'paused',
        'resumed',
        'cancelled_by_user',
        'file_progress',
        'file_status_changed',
        'file_encrypted',
        'file_decrypted',
        'progress',
        'status_changed',
        'scan_completed',
        'created',
      ]) {
        expect(
          buildDesktopNotification(
            _event(
              'backup',
              type,
              taskId: 'bk-1',
              event: <String, Object?>{
                'task_id': 'bk-1',
                'file_name': 'a.txt',
                'new_status': 'completed',
              },
            ),
          ),
          isNull,
          reason: 'backup/$type must not toast',
        );
      }
    });

    test(
      'share sync run_completed includes change counts and optional failures',
      () {
        final DesktopNotification notification = buildDesktopNotification(
          _event(
            'share_sync',
            'run_completed',
            taskId: 'sub-1',
            event: <String, Object?>{
              'run_id': 'run-1',
              'subscription_id': 'sub-1',
              'added': 2,
              'modified': 1,
              'removed': 0,
              'failed': 1,
              'owner_uid': 0,
            },
          ),
          resolvedName: '工作资料',
        )!;
        expect(notification.title, '分享同步完成');
        expect(notification.body, '工作资料\n新增 2 个，修改 1 个，删除 0 个，失败 1 个');
      },
    );

    test('share sync run_completed without counts shows only the name', () {
      final DesktopNotification notification = buildDesktopNotification(
        _event('share_sync', 'run_completed', taskId: 'sub-1'),
        resolvedName: '工作资料',
      )!;
      expect(notification.body, '工作资料');
    });

    test(
      'share sync run_failed and run_cancelled use distinct titles and errors',
      () {
        final DesktopNotification failed = buildDesktopNotification(
          _event(
            'share_sync',
            'run_failed',
            taskId: 'sub-1',
            event: <String, Object?>{
              'run_id': 'run-2',
              'error': '分享链接已失效',
              'reason': 'link_invalid',
            },
          ),
          resolvedName: '工作资料',
        )!;
        expect(failed.title, '分享同步失败');
        expect(failed.body, '工作资料\n错误：分享链接已失效');

        final DesktopNotification cancelled = buildDesktopNotification(
          _event('share_sync', 'run_cancelled', taskId: 'sub-1'),
          resolvedName: '工作资料',
        )!;
        expect(cancelled.title, '分享同步已取消');
        expect(cancelled.body, '工作资料\n本次同步已取消');
      },
    );

    test(
      'only run-level share-sync terminal events notify (never item events)',
      () {
        for (final String type in <String>[
          'item_status_changed',
          'item_progress',
          'item_scheduled',
          'run_started',
          'scan_progress',
          'diff_detected',
          'subscription_created',
          'subscription_updated',
          'subscription_deleted',
          'status_changed',
        ]) {
          expect(
            buildDesktopNotification(
              _event(
                'share_sync',
                type,
                taskId: 'sub-1',
                event: <String, Object?>{
                  'run_id': 'run-1',
                  'subscription_id': 'sub-1',
                  'status': 'failed',
                  'error': 'item failed',
                  'name': 'item.txt',
                },
              ),
            ),
            isNull,
            reason: 'share_sync/$type must not toast',
          );
        }
      },
    );
  });

  group('DesktopNotificationBuilder — exclusions and malformed input', () {
    test('all non-terminal transfer lifecycle events are ignored', () {
      final Map<String, List<String>> ignored = <String, List<String>>{
        'download': <String>[
          'created',
          'skipped',
          'progress',
          'status_changed',
          'paused',
          'resumed',
          'deleted',
          'decrypt_progress',
          'decrypt_completed',
        ],
        'folder': <String>[
          'created',
          'progress',
          'status_changed',
          'scan_completed',
          'paused',
          'resumed',
          'deleted',
        ],
        'upload': <String>[
          'created',
          'progress',
          'status_changed',
          'paused',
          'resumed',
          'deleted',
          'encrypt_progress',
          'encrypt_completed',
          'skipped',
        ],
        'transfer': <String>[
          'created',
          'progress',
          'status_changed',
          'deleted',
        ],
      };
      ignored.forEach((String category, List<String> types) {
        for (final String type in types) {
          expect(
            buildDesktopNotification(
              _event(
                category,
                type,
                taskId: 't-1',
                event: <String, Object?>{
                  'task_id': 't-1',
                  'folder_id': 't-1',
                  'new_status': 'completed',
                  'old_status': 'failed',
                  'status': 'completed',
                  'error': 'not terminal',
                },
              ),
            ),
            isNull,
            reason: '$category/$type must never notify',
          );
        }
      });
    });

    test('status_changed carrying a terminal new_status is still ignored', () {
      expect(
        buildDesktopNotification(
          _event(
            'download',
            'status_changed',
            event: <String, Object?>{'new_status': 'completed'},
          ),
        ),
        isNull,
      );
      expect(
        buildDesktopNotification(
          _event(
            'upload',
            'status_changed',
            event: <String, Object?>{'new_status': 'failed', 'error': 'x'},
          ),
        ),
        isNull,
      );
    });

    test(
      'other categories (cloud_dl, scan, account, core) and unknown categories never notify',
      () {
        for (final String category in <String>[
          'cloud_dl',
          'scan',
          'account',
          'core',
          'backup_extra',
          '',
        ]) {
          for (final String type in <String>[
            'completed',
            'failed',
            'scan_completed',
            'updated',
          ]) {
            expect(
              buildDesktopNotification(_event(category, type, taskId: 'x')),
              isNull,
              reason: '$category/$type is not a supported desktop notification',
            );
          }
        }
      },
    );

    test(
      'heartbeat, lagged and resync synthetic events never notify even with terminal-looking names',
      () {
        final CoreEvent heartbeat = _event('core', 'heartbeat');
        expect(heartbeat.isHeartbeat, isTrue);
        expect(buildDesktopNotification(heartbeat), isNull);

        final CoreEvent lagged = _event(
          'core',
          'lagged',
          rawPayload: '{"skipped": 12}',
        );
        expect(lagged.isLagged, isTrue);
        expect(buildDesktopNotification(lagged), isNull);

        final CoreEvent resync = _event('core', 'resync');
        expect(resync.isResync, isTrue);
        expect(buildDesktopNotification(resync), isNull);

        // A synthetic-looking payload under a supported category is data only;
        // synthetic classification is category+event type based.
        final CoreEvent terminal = _event(
          'download',
          'completed',
          taskId: 'dl-1',
          event: <String, Object?>{'is_backup': false},
          rawPayload: jsonEncode(<String, Object?>{
            'category': 'core',
            'event': <String, Object?>{'type': 'resync'},
          }),
        );
        expect(
          buildDesktopNotification(terminal, resolvedName: 'a.bin')?.title,
          '下载完成',
        );
      },
    );

    test(
      'malformed, empty or unexpected payloads never throw and keep fallbacks',
      () {
        for (final String payload in <String>[
          '',
          'not-json{',
          '[]',
          '"text"',
          'null',
          '{"category":"download","event":[]}',
          '{"category":"download","event":null}',
          '{"category":"download"}',
          '{"event":{"broken":true}}',
        ]) {
          final CoreEvent event = _event(
            'download',
            'completed',
            taskId: 'dl-abcdef123456',
            rawPayload: payload,
          );
          final DesktopNotification notification = buildDesktopNotification(
            event,
          )!;
          expect(notification.title, '下载完成');
          expect(notification.body, '任务 dl-abcde');
        }
        final CoreEvent failed = _event(
          'upload',
          'failed',
          taskId: 'up-badpayload',
          rawPayload: '{"event": [1,2,3]}',
        );
        expect(buildDesktopNotification(failed)!.body, '任务 up-badpa\n错误：未知错误');
      },
    );

    test('accepts a flat payload without the event envelope', () {
      final CoreEvent event = _event(
        'download',
        'completed',
        taskId: 'dl-flat',
        rawPayload: jsonEncode(<String, Object?>{
          'event_type': 'completed',
          'file_name': 'flat.bin',
        }),
      );
      final DesktopNotification notification = buildDesktopNotification(event)!;
      expect(notification.title, '下载完成');
      expect(notification.body, 'flat.bin');
    });
  });

  group('DesktopNotificationBuilder — names, errors and truncation', () {
    test('payload name keys are recognized and whitespace is collapsed', () {
      for (final String key in <String>[
        'fileName',
        'file_name',
        'name',
        'config_name',
        'subscription_name',
        'subscriptionName',
        'original_filename',
        'remote_path',
        'remotePath',
        'local_path',
        'localPath',
        'path',
      ]) {
        final DesktopNotification notification = buildDesktopNotification(
          _event(
            'download',
            'completed',
            taskId: 'dl-1',
            event: <String, Object?>{key: '  报告\n  终稿.pdf  '},
          ),
        )!;
        expect(notification.body, '报告 终稿.pdf', reason: 'payload key $key');
      }
    });

    test('name priority: resolvedName > payload name > task id fallback', () {
      CoreEvent completed({
        String taskId = 'abcdef1234567890',
        String? payloadName,
      }) {
        return _event(
          'download',
          'completed',
          taskId: taskId,
          event: <String, Object?>{'file_name': ?payloadName},
        );
      }

      expect(
        buildDesktopNotification(
          completed(payloadName: 'payload.bin'),
          resolvedName: 'resolved.bin',
        )!.body,
        'resolved.bin',
      );
      expect(
        buildDesktopNotification(
          completed(payloadName: 'payload.bin'),
          resolvedName: '   ',
        )!.body,
        'payload.bin',
      );
      expect(buildDesktopNotification(completed())!.body, '任务 abcdef12');
      expect(
        buildDesktopNotification(completed(taskId: 'task1'))!.body,
        '任务 task1',
      );
      expect(buildDesktopNotification(completed(taskId: '  '))!.body, '任务');
      // Payload task id is a last resort when the outer task id is empty.
      expect(
        buildDesktopNotification(
          _event(
            'download',
            'completed',
            taskId: '',
            event: <String, Object?>{'task_id': 'payload-task-9999999'},
          ),
        )!.body,
        '任务 payload-',
      );
    });

    test('error extraction priority and whitespace normalization', () {
      DesktopNotification failed(Map<String, Object?> payload) {
        return buildDesktopNotification(
          _event('download', 'failed', taskId: 'dl-1', event: payload),
          resolvedName: '电影.mp4',
        )!;
      }

      expect(failed(<String, Object?>{'error': '主错误'}).body, '电影.mp4\n错误：主错误');
      expect(
        failed(<String, Object?>{
          'error': '  ',
          'error_message': '备选\n消息',
          'message': '最末消息',
        }).body,
        '电影.mp4\n错误：备选 消息',
      );
      expect(
        failed(<String, Object?>{
          'error_message': '备选消息',
          'message': '最末消息',
        }).body,
        '电影.mp4\n错误：备选消息',
      );
      expect(
        failed(<String, Object?>{'error': '主错误', 'error_message': '备选'}).body,
        '电影.mp4\n错误：主错误',
      );
      expect(
        failed(<String, Object?>{'error': '', 'error_message': 42}).body,
        '电影.mp4\n错误：未知错误',
      );
      expect(failed(<String, Object?>{}).body, '电影.mp4\n错误：未知错误');
    });

    test(
      'long error messages are truncated (160) and the whole body stays within 200',
      () {
        final String longError = List<String>.filled(300, '错').join();
        final DesktopNotification withShortName = buildDesktopNotification(
          _event(
            'download',
            'failed',
            taskId: 'dl-1',
            event: <String, Object?>{'error': longError},
          ),
          resolvedName: '电影.mp4',
        )!;
        final List<String> lines = withShortName.body.split('\n');
        expect(
          withShortName.body.length,
          lessThanOrEqualTo(kDesktopNotificationMaxBodyLength),
        );
        expect(lines.last, startsWith('错误：'));
        expect(lines.last.endsWith('…'), isTrue);
        expect(lines.last.length, 3 + kDesktopNotificationMaxErrorLength);

        final DesktopNotification withLongName = buildDesktopNotification(
          _event(
            'upload',
            'failed',
            taskId: 'up-1',
            event: <String, Object?>{'error': longError},
          ),
          resolvedName: List<String>.filled(200, '名').join(),
        )!;
        expect(withLongName.body.length, kDesktopNotificationMaxBodyLength);
        expect(withLongName.body.endsWith('…'), isTrue);
        final String firstLine = withLongName.body.split('\n').first;
        expect(firstLine.length, kDesktopNotificationMaxNameLength);
        expect(firstLine.endsWith('…'), isTrue);
      },
    );

    test('short messages/names are not truncated and Unicode survives', () {
      final DesktopNotification notification = buildDesktopNotification(
        _event(
          'transfer',
          'failed',
          taskId: 'tr-1',
          event: <String, Object?>{'error': '《资料》空间不足 🚀'},
        ),
        resolvedName: '照片 · 2026',
      )!;
      expect(notification.body, '照片 · 2026\n错误：《资料》空间不足 🚀');
    });
  });

  group('resolveDesktopNotificationName', () {
    test(
      'resolves download/folder names from downloads, upload names from uploads, transfer jobs from jobs',
      () {
        final List<TransferTask> downloads = <TransferTask>[
          _task(id: 'dl-1', name: '电影.mp4'),
          _task(id: 'folder-1', name: '照片合集'),
        ];
        final List<TransferTask> uploads = <TransferTask>[
          _task(id: 'up-1', name: '合同.pdf', kind: TransferKind.upload),
        ];
        final List<TransferJob> jobs = <TransferJob>[
          _job(id: 'tr-1', fileName: '资料合集'),
        ];

        expect(
          resolveDesktopNotificationName(
            _event('download', 'completed', taskId: 'dl-1'),
            downloads: downloads,
            uploads: uploads,
            jobs: jobs,
          ),
          '电影.mp4',
        );
        expect(
          resolveDesktopNotificationName(
            _event('folder', 'failed', taskId: 'folder-1'),
            downloads: downloads,
          ),
          '照片合集',
        );
        expect(
          resolveDesktopNotificationName(
            _event('upload', 'completed', taskId: 'up-1'),
            downloads: downloads,
            uploads: uploads,
          ),
          '合同.pdf',
        );
        expect(
          resolveDesktopNotificationName(
            _event('transfer', 'completed', taskId: 'tr-1'),
            downloads: downloads,
            jobs: jobs,
          ),
          '资料合集',
        );
      },
    );

    test(
      'unknown category, missing id, empty id and empty name return null',
      () {
        final List<TransferTask> downloads = <TransferTask>[
          _task(id: 'dl-empty', name: '   '),
        ];
        final List<TransferTask> uploads = <TransferTask>[
          _task(id: 'up-other', name: '合同.pdf', kind: TransferKind.upload),
        ];
        final List<TransferJob> jobs = <TransferJob>[_job(id: 'tr-other')];

        expect(
          resolveDesktopNotificationName(
            _event('download', 'completed', taskId: 'missing'),
            downloads: downloads,
          ),
          isNull,
        );
        expect(
          resolveDesktopNotificationName(
            _event('download', 'completed', taskId: 'dl-empty'),
            downloads: downloads,
          ),
          isNull,
        );
        expect(
          resolveDesktopNotificationName(
            _event('download', 'completed', taskId: '  '),
            downloads: downloads,
          ),
          isNull,
        );
        // Category-specific: a download id does not resolve from uploads.
        expect(
          resolveDesktopNotificationName(
            _event('download', 'completed', taskId: 'up-other'),
            uploads: uploads,
          ),
          isNull,
        );
        for (final String category in <String>[
          'backup',
          'share_sync',
          'cloud_dl',
          'scan',
          'account',
        ]) {
          expect(
            resolveDesktopNotificationName(
              _event(category, 'completed', taskId: 'dl-1'),
              downloads: downloads,
              uploads: uploads,
              jobs: jobs,
            ),
            isNull,
            reason: 'category $category has no snapshot name resolver',
          );
        }
        expect(
          resolveDesktopNotificationName(
            _event('transfer', 'completed', taskId: 'tr-other'),
            jobs: jobs,
          ),
          '资料合集',
        );
      },
    );
  });

  group('DesktopNotificationDeduplicator', () {
    test(
      'drops duplicate positive seq across categories/tasks and replayed keys inside the window',
      () {
        final DateTime now = DateTime(2026, 1, 1, 12);
        final DesktopNotificationDeduplicator dedupe =
            DesktopNotificationDeduplicator(now: () => now);
        final CoreEvent first = _event(
          'download',
          'completed',
          taskId: 'dl-1',
          seq: 7,
        );
        expect(dedupe.shouldNotify(first), isTrue);

        // Same sequence, even for a different task/category, is always a duplicate.
        expect(
          dedupe.shouldNotify(
            _event('download', 'completed', taskId: 'dl-2', seq: 7),
          ),
          isFalse,
        );
        // New sequence, but same category+task+event inside the window: replayed
        // terminal event after reconnect/resync.
        expect(
          dedupe.shouldNotify(
            _event('download', 'completed', taskId: 'dl-1', seq: 8),
          ),
          isFalse,
        );
        // Different task, different event type: both are distinct notifications.
        expect(
          dedupe.shouldNotify(
            _event('download', 'completed', taskId: 'dl-2', seq: 9),
          ),
          isTrue,
        );
        expect(
          dedupe.shouldNotify(
            _event('download', 'failed', taskId: 'dl-1', seq: 10),
          ),
          isTrue,
        );
        expect(
          dedupe.shouldNotify(
            _event('upload', 'completed', taskId: 'dl-1', seq: 11),
          ),
          isTrue,
        );
      },
    );

    test(
      'key window expires exactly after its duration; positive seq stays remembered',
      () {
        DateTime now = DateTime(2026, 1, 1, 12);
        final DesktopNotificationDeduplicator dedupe =
            DesktopNotificationDeduplicator(now: () => now);
        expect(
          dedupe.shouldNotify(
            _event('download', 'completed', taskId: 'dl-1', seq: 1),
          ),
          isTrue,
        );
        now = now.add(
          kDesktopNotificationDedupeWindow - const Duration(seconds: 1),
        );
        expect(
          dedupe.shouldNotify(
            _event('download', 'completed', taskId: 'dl-1', seq: 2),
          ),
          isFalse,
        );
        now = now.add(const Duration(seconds: 1));
        expect(
          dedupe.shouldNotify(
            _event('download', 'completed', taskId: 'dl-1', seq: 3),
          ),
          isTrue,
        );
        // Seq 1 is still remembered even after the window / other additions.
        expect(
          dedupe.shouldNotify(
            _event('upload', 'failed', taskId: 'up-1', seq: 1),
          ),
          isFalse,
        );
      },
    );

    test(
      'seq <= 0 events are deduped by key only and can notify again after the window',
      () {
        DateTime now = DateTime(2026, 1, 1, 12);
        final DesktopNotificationDeduplicator dedupe =
            DesktopNotificationDeduplicator(now: () => now);
        final CoreEvent first = _event(
          'download',
          'completed',
          taskId: 'dl-1',
          seq: 0,
        );
        expect(dedupe.shouldNotify(first), isTrue);
        expect(
          dedupe.shouldNotify(
            _event('download', 'completed', taskId: 'dl-1', seq: 0),
          ),
          isFalse,
        );
        now = now.add(kDesktopNotificationDedupeWindow);
        expect(
          dedupe.shouldNotify(
            _event('download', 'completed', taskId: 'dl-1', seq: 0),
          ),
          isTrue,
        );
      },
    );

    test('reset clears both caches; bounded capacity evicts old entries', () {
      final DateTime now = DateTime(2026, 1, 1, 12);
      final DesktopNotificationDeduplicator dedupe =
          DesktopNotificationDeduplicator(now: () => now, maxEntries: 2);
      expect(
        dedupe.shouldNotify(
          _event('download', 'completed', taskId: 'a', seq: 1),
        ),
        isTrue,
      );
      expect(
        dedupe.shouldNotify(
          _event('download', 'completed', taskId: 'b', seq: 2),
        ),
        isTrue,
      );
      expect(
        dedupe.shouldNotify(
          _event('download', 'completed', taskId: 'c', seq: 3),
        ),
        isTrue,
      );
      // Seq 1 and key 'a' have been evicted by the two-entry bound.
      expect(
        dedupe.shouldNotify(
          _event('download', 'completed', taskId: 'a', seq: 1),
        ),
        isTrue,
      );
      dedupe.reset();
      expect(
        dedupe.shouldNotify(
          _event('download', 'completed', taskId: 'a', seq: 1),
        ),
        isTrue,
      );
    });
  });

  group('DesktopNotificationController', () {
    late StreamController<CoreEvent> stream;
    late _FakeNotificationPlatform platform;
    late List<String> logs;
    DesktopNotificationController? controller;

    setUp(() {
      stream = StreamController<CoreEvent>.broadcast();
      platform = _FakeNotificationPlatform();
      logs = <String>[];
    });

    tearDown(() async {
      controller?.dispose();
      controller = null;
      await stream.close();
    });

    DesktopNotificationController create({
      bool enabled = true,
      DesktopNotificationNameResolver? resolver,
      DesktopNotificationDeduplicator? dedupe,
    }) {
      final DesktopNotificationController c = DesktopNotificationController(
        notificationPlatform: platform,
        events: stream.stream,
        startEnabled: enabled,
        resolvedNameResolver: resolver,
        deduplicator: dedupe,
        onLog: logs.add,
      );
      controller = c;
      return c;
    }

    test(
      'maps terminal events, ignores progress/paused/cancelled and publishes in order',
      () async {
        create(
          resolver: (CoreEvent e) => switch (e.taskId) {
            'dl-1' => '电影.mp4',
            'up-1' => '合同.pdf',
            _ => null,
          },
        );
        stream.add(
          _event(
            'download',
            'progress',
            taskId: 'dl-1',
            seq: 1,
            event: <String, Object?>{'progress': 50.0},
          ),
        );
        stream.add(_event('download', 'paused', taskId: 'dl-1', seq: 2));
        stream.add(_event('download', 'completed', taskId: 'dl-1', seq: 3));
        stream.add(_event('download', 'resumed', taskId: 'dl-1', seq: 4));
        stream.add(_event('download', 'deleted', taskId: 'dl-1', seq: 5));
        stream.add(
          _event(
            'upload',
            'failed',
            taskId: 'up-1',
            seq: 6,
            event: <String, Object?>{'error': '分片校验失败'},
          ),
        );
        stream.add(_event('core', 'resync', seq: 0));
        stream.add(
          _event('core', 'lagged', seq: 0, rawPayload: '{"skipped":2}'),
        );
        stream.add(_event('core', 'heartbeat', seq: 7));
        await _flush();

        expect(platform.shown, <({String title, String body})>[
          (title: '下载完成', body: '电影.mp4'),
          (title: '上传失败', body: '合同.pdf\n错误：分片校验失败'),
        ]);
        expect(logs, isEmpty);
      },
    );

    test(
      'disabled at construction sends nothing; enabling starts, disabling stops and re-enabling resumes',
      () async {
        final DesktopNotificationController c = create(
          enabled: false,
          resolver: (CoreEvent e) => e.taskId,
        );
        stream.add(_event('download', 'completed', taskId: 'task-a', seq: 1));
        await _flush();
        expect(platform.shown, isEmpty);

        c.setEnabled(true);
        stream.add(_event('download', 'completed', taskId: 'task-b', seq: 2));
        await _flush();
        expect(platform.shown, <({String title, String body})>[
          (title: '下载完成', body: 'task-b'),
        ]);

        // First show stays in-flight; a second event queues behind it.
        final Completer<void> gate = Completer<void>();
        platform.gate = gate;
        stream.add(_event('download', 'completed', taskId: 'task-c', seq: 3));
        await _flush();
        stream.add(_event('download', 'completed', taskId: 'task-d', seq: 4));
        await _flush();
        expect(platform.shown.length, 2);
        c.setEnabled(false);
        gate.complete();
        await _flush();
        // task-d was queued while enabled but skipped because the setting is off
        // at delivery time; the already in-flight task-c naturally finished.
        expect(platform.shown.length, 2);
        expect(platform.shown.last.body, 'task-c');

        c.setEnabled(true);
        stream.add(_event('download', 'completed', taskId: 'task-e', seq: 5));
        await _flush();
        expect(platform.shown.length, 3);
        expect(platform.shown.last.body, 'task-e');
        expect(c.isEnabled, isTrue);
      },
    );

    test(
      'dedupes same seq / reconnects / resync re-deliveries within the window',
      () async {
        DateTime now = DateTime(2026, 1, 1, 12);
        create(
          dedupe: DesktopNotificationDeduplicator(now: () => now),
          resolver: (CoreEvent e) => e.taskId,
        );
        final CoreEvent completed = _event(
          'download',
          'completed',
          taskId: 'dl-1',
          seq: 1,
        );
        stream.add(completed);
        await _flush();
        expect(platform.shown.length, 1);

        // Exact replay.
        stream.add(completed);
        // Reconnect/resync then re-delivery with the same seq.
        stream.add(_event('core', 'resync', seq: 0));
        stream.add(_event('download', 'completed', taskId: 'dl-1', seq: 1));
        await _flush();
        expect(platform.shown.length, 1);

        // Re-delivered event with a fresh sequence but same category/task/type.
        stream.add(_event('download', 'completed', taskId: 'dl-1', seq: 2));
        await _flush();
        expect(platform.shown.length, 1);

        // A different task is independent.
        stream.add(_event('download', 'completed', taskId: 'dl-2', seq: 3));
        await _flush();
        expect(platform.shown.length, 2);
        expect(platform.shown.last.body, 'dl-2');

        // After the short window the same task completing again (e.g. a retried
        // task) notifies once more.
        now = now.add(kDesktopNotificationDedupeWindow);
        stream.add(_event('download', 'completed', taskId: 'dl-1', seq: 4));
        await _flush();
        expect(platform.shown.length, 3);
        expect(platform.shown.last.body, 'dl-1');
        expect(logs, isEmpty);
      },
    );

    test(
      'platform errors are swallowed and logged once until a later success, then a new failure logs again',
      () async {
        final DesktopNotificationController c = create(
          resolver: (CoreEvent e) => e.taskId,
        );
        platform.error = StateError('native toast failed');
        stream.add(_event('download', 'completed', taskId: 'task-1', seq: 1));
        await _flush();
        expect(platform.shown.length, 1);
        expect(logs.length, 1);
        expect(logs.single, contains('native toast failed'));
        expect(c.isDisposed, isFalse);

        // Still failing: every attempt is made, but no log spam and no throw.
        stream.add(_event('upload', 'failed', taskId: 'task-2', seq: 2));
        await _flush();
        expect(platform.shown.length, 2);
        expect(logs.length, 1);

        // Recovery resets the latch.
        platform.error = null;
        stream.add(_event('download', 'completed', taskId: 'task-3', seq: 3));
        await _flush();
        expect(platform.shown.length, 3);
        expect(logs.length, 1);

        platform.error = StateError('second failure');
        stream.add(_event('transfer', 'failed', taskId: 'task-4', seq: 4));
        await _flush();
        expect(platform.shown.length, 4);
        expect(logs.length, 2);
        expect(logs.last, contains('second failure'));
      },
    );

    test(
      'a throwing name resolver is ignored and the task id fallback is still delivered',
      () async {
        create(resolver: (CoreEvent e) => throw StateError('lookup exploded'));
        stream.add(
          _event('download', 'completed', taskId: 'dl-bad-resolver', seq: 1),
        );
        await _flush();
        expect(platform.shown.single.title, '下载完成');
        expect(platform.shown.single.body, '任务 dl-bad-r');
        expect(logs, isEmpty);
      },
    );

    test(
      'slow shows are serialized so notifications arrive in event order',
      () async {
        create(resolver: (CoreEvent e) => e.taskId);
        final Completer<void> gate = Completer<void>();
        platform.gate = gate;
        stream.add(_event('download', 'completed', taskId: 'task-1', seq: 1));
        stream.add(_event('download', 'completed', taskId: 'task-2', seq: 2));
        stream.add(_event('download', 'completed', taskId: 'task-3', seq: 3));
        await _flush();
        expect(platform.shown.length, 1);
        expect(platform.shown.single.body, 'task-1');
        gate.complete();
        await _flush();
        expect(
          platform.shown
              .map((({String title, String body}) n) => n.body)
              .toList(),
          <String>['task-1', 'task-2', 'task-3'],
        );
      },
    );

    test(
      'dispose cancels the subscription and drops queued notifications',
      () async {
        final DesktopNotificationController c = create(
          resolver: (CoreEvent e) => e.taskId,
        );
        final Completer<void> gate = Completer<void>();
        platform.gate = gate;
        stream.add(_event('download', 'completed', taskId: 'task-1', seq: 1));
        await _flush();
        stream.add(_event('download', 'completed', taskId: 'task-2', seq: 2));
        await _flush();
        expect(platform.shown.length, 1);

        c.dispose();
        expect(c.isDisposed, isTrue);
        gate.complete();
        await _flush();
        expect(platform.shown.length, 1);

        stream.add(_event('download', 'completed', taskId: 'task-3', seq: 3));
        await _flush();
        expect(platform.shown.length, 1);
        c.setEnabled(false);
        c.setEnabled(true);
        expect(c.isDisposed, isTrue);
        c.dispose(); // idempotent
      },
    );

    test(
      'events never notify when the preference is off and stream errors do not break later delivery',
      () async {
        final DesktopNotificationController c = create(
          enabled: false,
          resolver: (CoreEvent e) => e.taskId,
        );
        stream.add(_event('upload', 'completed', taskId: 'ignored', seq: 1));
        await _flush();
        expect(platform.shown, isEmpty);

        // Re-enable and inject a stream error first: it is logged, not thrown.
        c.setEnabled(true);
        stream.addError(StateError('event source hiccup'));
        await _flush();
        expect(logs.length, 1);
        expect(logs.single, contains('event source hiccup'));
        stream.add(_event('upload', 'completed', taskId: 'delivered', seq: 2));
        await _flush();
        expect(platform.shown.single.body, 'delivered');
      },
    );
  });

  group('WindowsLocalNotificationPlatform', () {
    test(
      'runs localNotifier.setup once then shows every notification',
      () async {
        int setupCalls = 0;
        final List<({String title, String body})> shown =
            <({String title, String body})>[];
        final WindowsLocalNotificationPlatform platform =
            WindowsLocalNotificationPlatform(
              setup: () async {
                setupCalls++;
              },
              show: ({required String title, required String body}) async {
                shown.add((title: title, body: body));
              },
              isWindows: () => true,
            );
        expect(setupCalls, 0, reason: 'construction must not run native setup');
        expect(platform.isInitialized, isFalse);

        await platform.show(title: '下载完成', body: '电影.mp4');
        await platform.show(title: '上传失败', body: '合同.pdf\n错误：网络中断');
        await platform.show(title: '转存完成', body: '资料合集');

        expect(setupCalls, 1);
        expect(platform.isInitialized, isTrue);
        expect(shown, <({String title, String body})>[
          (title: '下载完成', body: '电影.mp4'),
          (title: '上传失败', body: '合同.pdf\n错误：网络中断'),
          (title: '转存完成', body: '资料合集'),
        ]);
      },
    );

    test('concurrent first shows share a single setup attempt', () async {
      int setupCalls = 0;
      final Completer<void> setupGate = Completer<void>();
      final List<String> bodies = <String>[];
      final WindowsLocalNotificationPlatform platform =
          WindowsLocalNotificationPlatform(
            setup: () async {
              setupCalls++;
              await setupGate.future;
            },
            show: ({required String title, required String body}) async {
              bodies.add(body);
            },
            isWindows: () => true,
          );

      final Future<void> first = platform.show(title: 'T1', body: 'B1');
      final Future<void> second = platform.show(title: 'T2', body: 'B2');
      final Future<void> third = platform.show(title: 'T3', body: 'B3');
      await _flush();
      expect(setupCalls, 1);
      expect(bodies, isEmpty);
      setupGate.complete();
      await Future.wait(<Future<void>>[first, second, third]);
      expect(setupCalls, 1);
      expect(bodies, <String>['B1', 'B2', 'B3']);
      expect(platform.isInitialized, isTrue);
    });

    test('non-Windows platform refuses before calling setup or show', () async {
      int setupCalls = 0;
      final List<String> bodies = <String>[];
      final WindowsLocalNotificationPlatform platform =
          WindowsLocalNotificationPlatform(
            setup: () async {
              setupCalls++;
            },
            show: ({required String title, required String body}) async {
              bodies.add(body);
            },
            isWindows: () => false,
          );

      await expectLater(
        platform.show(title: 'T', body: 'B'),
        throwsA(isA<UnsupportedError>()),
      );
      expect(setupCalls, 0);
      expect(bodies, isEmpty);
      expect(platform.isInitialized, isFalse);
    });

    test(
      'a failed setup is retried by a later show; once initialized setup never reruns',
      () async {
        int setupCalls = 0;
        final List<String> bodies = <String>[];
        final WindowsLocalNotificationPlatform platform =
            WindowsLocalNotificationPlatform(
              setup: () async {
                setupCalls++;
                if (setupCalls == 1) throw StateError('WinToast init failed');
              },
              show: ({required String title, required String body}) async {
                bodies.add(body);
              },
              isWindows: () => true,
            );

        await expectLater(
          platform.show(title: 'T1', body: 'B1'),
          throwsA(isA<StateError>()),
        );
        expect(setupCalls, 1);
        expect(bodies, isEmpty);
        expect(platform.isInitialized, isFalse);

        await platform.show(title: 'T2', body: 'B2');
        expect(setupCalls, 2);
        expect(bodies, <String>['B2']);
        expect(platform.isInitialized, isTrue);

        await platform.show(title: 'T3', body: 'B3');
        expect(setupCalls, 2);
        expect(bodies, <String>['B2', 'B3']);
      },
    );

    test(
      'show errors propagate from the platform but setup is not repeated afterwards',
      () async {
        int setupCalls = 0;
        int showCalls = 0;
        final List<String> bodies = <String>[];
        final WindowsLocalNotificationPlatform platform =
            WindowsLocalNotificationPlatform(
              setup: () async {
                setupCalls++;
              },
              show: ({required String title, required String body}) async {
                showCalls++;
                if (showCalls == 1) throw StateError('notify failed');
                bodies.add(body);
              },
              isWindows: () => true,
            );

        await expectLater(
          platform.show(title: 'T1', body: 'B1'),
          throwsA(isA<StateError>()),
        );
        expect(setupCalls, 1);
        expect(bodies, isEmpty);
        await platform.show(title: 'T2', body: 'B2');
        expect(setupCalls, 1);
        expect(bodies, <String>['B2']);
      },
    );
  });
}
