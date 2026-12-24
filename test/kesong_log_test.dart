import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/core/diagnostics/kesong_log.dart';
import 'package:kesong/features/settings/diagnostics_export_sheet.dart';

void main() {
  final log = KesongLog.instance;

  setUp(() {
    log.resetForTesting();
  });

  tearDown(() async {
    await log.flush();
    log.resetForTesting();
  });

  group('脱敏', () {
    test('URL 去掉查询参数与用户信息，保留协议域名路径', () {
      final text = sanitizeKesongLogText(
        '拉流 https://user:pass@m7.music.126.net/2026/abc.mp3?token=rawToken&sig=rawSig#frag 失败',
      );
      expect(text, contains('https://m7.music.126.net/2026/abc.mp3'));
      expect(text, isNot(contains('rawToken')));
      expect(text, isNot(contains('rawSig')));
      expect(text, isNot(contains('user:pass')));
      expect(text, contains('失败'));
    });

    test('Cookie、Bearer、明文凭证、邮箱与手机号都会打码', () {
      final text = sanitizeKesongLogText(
        'Cookie: sid=rawCookie; token=rawToken\n'
        'Authorization: Bearer rawBearer\n'
        'password=hunter2 phone=13812345678\n紧急联系 13812345678 singer@example.com',
      );
      expect(text, isNot(contains('rawCookie')));
      expect(text, isNot(contains('rawToken')));
      expect(text, isNot(contains('rawBearer')));
      expect(text, isNot(contains('hunter2')));
      expect(text, isNot(contains('13812345678')));
      expect(text, isNot(contains('singer@example.com')));
      expect(text, contains('138****5678'));
      expect(text, contains('***@***'));
    });

    test('字段脱敏递归处理，敏感键整项替换为星号', () {
      final clean = sanitizeKesongLogFields(<String, Object?>{
        'headers': <String, Object?>{
          'Authorization': 'Bearer secret',
          'X-Api-Key': 'key-123',
          'X-Trace-Id': 'trace-456',
        },
        'token': 'top-secret',
        'phoneNumber': '13812345678',
        'url': 'https://cdn.example.com/a.flac?sign=abc',
        'resolver': '宇宙音源',
      });
      final headers = clean['headers']! as Map<String, Object?>;
      expect(headers['Authorization'], '***');
      expect(headers['X-Api-Key'], '***');
      expect(headers['X-Trace-Id'], 'trace-456');
      expect(clean['token'], '***');
      expect(clean['phoneNumber'], '***');
      expect(clean['url'], 'https://cdn.example.com/a.flac');
      expect(clean['resolver'], '宇宙音源');
    });

    test('写入日志时就脱敏，落盘 JSON 里也找不到原始签名和令牌', () async {
      final dir = await Directory.systemTemp.createTemp('kesong_log_redact_');
      addTearDown(() => dir.delete(recursive: true));
      await log.configure(directory: dir);
      log.error(
        'resolve',
        'resolve.failed',
        message: 'https://cdn.example.com/a.flac?token=rawUrlToken&sign=rawSign failed',
        fields: <String, Object?>{
          'url': 'https://cdn.example.com/b.flac?ekey=rawKey',
          'headers': <String, Object?>{'Cookie': 'sid=rawCookie'},
          'authorization': 'Bearer rawAuth',
          'phone': '13812345678',
        },
      );
      await log.flush();
      final content = File('${dir.path}/${KesongLog.activeFileName}')
          .readAsStringSync();
      for (final secret in <String>[
        'rawUrlToken',
        'rawSign',
        'rawKey',
        'rawCookie',
        'rawAuth',
        '13812345678',
      ]) {
        expect(content, isNot(contains(secret)), reason: secret);
      }
      expect(content, contains('https://cdn.example.com/a.flac'));
    });
  });

  group('查询与导出', () {
    final base = DateTime(2026, 12, 23, 10, 0, 0);
    final entries = <KesongLogEntry>[
      KesongLogEntry(
        at: DateTime(2026, 12, 23, 9, 59),
        level: KesongLogLevel.info,
        category: 'playback',
        event: 'play.start',
        message: '晴天 · 周杰伦',
        attemptId: 'p-a',
        fields: <String, Object?>{'preference': 'lossless'},
      ),
      KesongLogEntry(
        at: DateTime(2026, 12, 23, 10, 0),
        level: KesongLogLevel.warn,
        category: 'resolve',
        event: 'resolve.race.finish',
        message: '竞速超时',
        attemptId: 'p-a',
        fields: <String, Object?>{
          'cancelled': <String>['拾光音源'],
        },
      ),
      KesongLogEntry(
        at: DateTime(2026, 12, 23, 10, 5),
        level: KesongLogLevel.error,
        category: 'playback',
        event: 'playback.skip',
        message: '所有音源都放不了',
        attemptId: 'p-b',
        fields: <String, Object?>{'title': '稻香'},
      ),
    ];

    test('按时间段过滤为闭区间，并按时间正序返回', () {
      final filtered = filterKesongLogs(entries, from: base, to: base);
      expect(filtered.map((e) => e.event), <String>['resolve.race.finish']);
      final all = filterKesongLogs(entries);
      expect(all.map((e) => e.event), <String>[
        'play.start',
        'resolve.race.finish',
        'playback.skip',
      ]);
    });

    test('分类、级别与关键字可组合过滤', () {
      expect(
        filterKesongLogs(
          entries,
          categories: <String>{'playback'},
        ).map((e) => e.event),
        <String>['play.start', 'playback.skip'],
      );
      expect(
        filterKesongLogs(
          entries,
          levels: <KesongLogLevel>{KesongLogLevel.warn, KesongLogLevel.error},
        ).map((e) => e.event),
        <String>['resolve.race.finish', 'playback.skip'],
      );
      expect(
        filterKesongLogs(entries, query: '晴天').map((e) => e.event),
        <String>['play.start'],
      );
      expect(
        filterKesongLogs(entries, query: '拾光音源').map((e) => e.event),
        <String>['resolve.race.finish'],
      );
      expect(filterKesongLogs(entries, query: '不存在'), isEmpty);
    });

    test('导出文本包含时间段、环境、条数与单行可读日志', () {
      final text = buildKesongLogExport(
        entries: entries,
        environment: const KesongLogEnvironment(
          version: '1.0.7',
          channel: '开发通道',
          platform: 'iOS 26.3',
        ),
        exportedAt: base,
        from: DateTime(2026, 12, 23, 9, 30),
        to: DateTime(2026, 12, 23, 10, 2),
      );
      expect(text, contains('可颂音乐诊断日志'));
      expect(text, contains('应用版本：1.0.7 · 开发通道'));
      expect(text, contains('运行环境：iOS 26.3'));
      expect(text, contains('日志条数：3'));
      expect(text, contains('2026-12-23 09:30:00 ~ 2026-12-23 10:02:00'));
      expect(text, contains('WARN  resolve  resolve.race.finish'));
      expect(text, contains('p-a'));
      expect(text, contains('| 竞速超时 |'));
      // 每条日志一行，不把字段里的换行变成多行。
      final lines = const LineSplitter().convert(text);
      expect(lines.where((line) => line.startsWith('[')).length, 3);
    });

    test('全部记录时头部不输出空时间段', () {
      final text = buildKesongLogExport(
        entries: const <KesongLogEntry>[],
        environment: const KesongLogEnvironment(
          version: '1.0.7',
          channel: '正式通道',
          platform: 'Android 15',
        ),
        exportedAt: base,
      );
      expect(text, contains('时间范围：全部记录'));
      expect(text, contains('日志条数：0'));
    });

    test('预设时间段以当前时间向前计算，自定义使用起止值', () {
      final window = resolveDiagnosticsExportWindow(
        DiagnosticsExportPreset.last15m,
        base,
      );
      expect(window.from, base.subtract(const Duration(minutes: 15)));
      expect(window.to, base);
      final hour = resolveDiagnosticsExportWindow(
        DiagnosticsExportPreset.last1h,
        base,
      );
      expect(hour.from, base.subtract(const Duration(hours: 1)));
      final all = resolveDiagnosticsExportWindow(
        DiagnosticsExportPreset.all,
        base,
      );
      expect(all.from, isNull);
      expect(all.to, isNull);
      final customStart = base.subtract(const Duration(days: 1));
      final customEnd = base.subtract(const Duration(hours: 2));
      final custom = resolveDiagnosticsExportWindow(
        DiagnosticsExportPreset.custom,
        base,
        customStart: customStart,
        customEnd: customEnd,
      );
      expect(custom.from, customStart);
      expect(custom.to, customEnd);
    });

    test('导出文件真实写入临时目录并可读回', () async {
      final text = '可颂音乐诊断日志\n日志条数：0';
      final fileName =
          'kesong-test-${DateTime.now().microsecondsSinceEpoch}.txt';
      final path = await writeDiagnosticsExportFile(text, fileName);
      addTearDown(() {
        final file = File(path);
        if (file.existsSync()) file.deleteSync();
      });
      expect(File(path).readAsStringSync(), text);
      expect(path, endsWith(fileName));
    });

    test('导出文件名带本地日期时间', () {
      expect(
        buildDiagnosticsExportFileName(DateTime(2026, 3, 5, 7, 8, 9)),
        'kesong-log-20260305-070809.txt',
      );
    });

    test('单条日志格式化会压缩换行、保留关联 id 与字段', () {
      final line = formatKesongLogEntry(
        KesongLogEntry(
          at: DateTime(2026, 12, 23, 10, 0, 0, 123),
          level: KesongLogLevel.error,
          category: 'crash',
          event: 'flutter.error',
          message: '第一行\n第二行',
          attemptId: 'p-1',
          fields: <String, Object?>{'library': 'widgets', 'count': 2},
        ),
      );
      expect(line, contains('[2026-12-23 10:00:00.123] ERROR crash'));
      expect(line, contains('p-1'));
      expect(line, contains('第一行 ⏎ 第二行'));
      expect(line, contains('library="widgets"'));
      expect(line, isNot(contains('\n')));
    });
  });

  group('落盘、轮转与恢复', () {
    test('启动早期写下的日志在配置目录后补写入，重启后能读回', () async {
      final dir = await Directory.systemTemp.createTemp('kesong_log_boot_');
      addTearDown(() => dir.delete(recursive: true));
      log.info('app', 'app.start', message: '早期启动日志');
      await log.configure(directory: dir);
      log.info('playback', 'play.start', message: '晴天');
      await log.flush();

      expect(log.isPersistent, isTrue);
      final active = File('${dir.path}/${KesongLog.activeFileName}');
      expect(active.existsSync(), isTrue);
      final lines = active.readAsLinesSync();
      expect(lines.length, 2);

      // 模拟重启：清掉内存和连接，再用同一目录初始化。
      log.resetForTesting();
      await log.configure(directory: dir);
      expect(log.entries.map((e) => e.message), <String>['早期启动日志', '晴天']);
      final queried = await log.readEntries(
        from: DateTime.now().subtract(const Duration(minutes: 1)),
      );
      expect(queried.length, 2);
    });

    test('按大小轮转且只保留配置数量的备份文件', () async {
      final dir = await Directory.systemTemp.createTemp('kesong_log_rotate_');
      addTearDown(() => dir.delete(recursive: true));
      await log.configure(directory: dir, maxFileBytes: 4096, maxBackups: 2);
      for (var chunk = 0; chunk < 12; chunk++) {
        for (var index = 0; index < 5; index++) {
          log.info(
            'playback',
            'chunk.$chunk',
            message: '日志片段 $chunk-$index ${'长' * 420}',
          );
        }
        await log.flush();
      }

      final files = dir
          .listSync()
          .whereType<File>()
          .map((file) => file.uri.pathSegments.last)
          .toList();
      expect(files.length, lessThanOrEqualTo(3));
      expect(files, contains('kesong.1.log'));
      expect(files, contains('kesong.2.log'));
      expect(files.any((name) => name == 'kesong.3.log'), isFalse);

      final entries = await log.readEntries();
      expect(entries, isNotEmpty);
      // 最老的片段已经被滚掉，最新的一定还在。
      expect(entries.any((entry) => entry.event == 'chunk.0'), isFalse);
      expect(entries.any((entry) => entry.event == 'chunk.11'), isTrue);
      for (var i = 1; i < entries.length; i++) {
        expect(
          entries[i].at.isBefore(entries[i - 1].at),
          isFalse,
          reason: '读回的历史日志应按时间正序',
        );
      }
    });

    test('目录不可用时退回内存日志，清空会删除本地文件', () async {
      final temp = await File(
        '${Directory.systemTemp.path}/kesong_log_blocker_${DateTime.now().microsecondsSinceEpoch}',
      ).create();
      addTearDown(() async {
        if (await temp.exists()) await temp.delete();
      });
      await log.configure(directory: Directory('${temp.path}/logs'));
      expect(log.isPersistent, isFalse);
      log.info('app', 'memory.only', message: '只在内存里');
      expect(log.entries.single.message, '只在内存里');
      log.resetForTesting();

      final dir = await Directory.systemTemp.createTemp('kesong_log_clear_');
      addTearDown(() => dir.delete(recursive: true));
      await log.configure(directory: dir);
      log.info('app', 'one', message: '第一条');
      log.error('app', 'two', message: '第二条');
      await log.flush();
      expect(
        File('${dir.path}/${KesongLog.activeFileName}').existsSync(),
        isTrue,
      );

      await log.clear();
      expect(log.entries, isEmpty);
      expect(
        File('${dir.path}/${KesongLog.activeFileName}').existsSync(),
        isFalse,
      );
      expect(await log.readEntries(), isEmpty);
    });

    test('超长消息截断，条目字段数和列表长度封顶', () {
      log.info(
        'resolve',
        'huge',
        message: 'x' * 5000,
        fields: <String, Object?>{
          'trace': List<String>.generate(40, (i) => 'line-$i'),
          for (var i = 0; i < 40; i++) 'k$i': i,
        },
      );
      final entry = log.entries.single;
      expect(entry.message.length, lessThanOrEqualTo(2049));
      final trace = entry.fields['trace']! as List;
      expect(trace.length, 21);
      expect(trace.last, '…');
      expect(entry.fields.length, 33); // 32 个字段 + 省略提示
    });
  });
}
