import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/features/player/models/lyric.dart';

void main() {
  group('LRC 解析', () {
    test('识别并解析多时间标签、补零毫秒与排序', () {
      const raw =
          '\uFEFF[ar:周杰伦]\r\n'
          '[00:12.00][01:20.50]副歌一起唱\r\n'
          '[00:05]第一句\r\n'
          '[00:07.5]半秒\r\n'
          '[00:09.123]毫秒三位\r\n'
          '\r\n'
          '没有时间标签的行\r\n';
      final doc = parseLrc(raw);

      expect(doc.wordLevel, isFalse);
      expect(doc.lines.map((line) => line.text).toList(), <String>[
        '第一句',
        '半秒',
        '毫秒三位',
        '副歌一起唱',
        '副歌一起唱',
      ]);
      expect(doc.lines[0].time, 5.0);
      expect(doc.lines[1].time, 7.5);
      expect(doc.lines[2].time, 9.123);
      expect(doc.lines[3].time, 12.0);
      expect(doc.lines[4].time, 80.5);
      // 行时长 = 下一行起点；时间乱序时也按排序后的下一行计算。
      expect(doc.lines[0].end, 7.5);
      expect(doc.lines[3].end, 80.5);
      expect(doc.lines[4].end, 84.5);
    });

    test('同一时间重复标签不会产生负数时长', () {
      const raw = '[00:10.00]A\r\n[00:10.00]B\r\n[00:11.00]C';
      final doc = parseLrc(raw);
      expect(doc.lines.length, 3);
      expect(doc.lines[0].end, 10.0);
      expect(doc.lines[1].end, 11.0);
      expect(doc.lines[2].end, 15.0);
      expect(doc.activeIndexAt(9.9), -1);
      expect(doc.activeIndexAt(10.0), 1);
    });

    test('空文本和纯噪声返回空文档', () {
      expect(parseLyric('   \n\r\n').isEmpty, isTrue);
      expect(parseLrc('[ti:只有标题]\n[by:无]').isEmpty, isTrue);
      expect(parseLrc('[00:01.00]').isEmpty, isTrue);
    });
  });

  group('KRC 解析', () {
    test('识别逐字时间轴并保留词级信息', () {
      const raw =
          '[id:\$00000000]\r\n'
          '[ti:测试]\r\n'
          '[1000,1500]<0,500,0>你<500,500,0>好<1000,500,0>呀\r\n'
          '[3000,1000]<0,400,0>世<400,400,0>界\r\n'
          '[4000,800]翻译行没有逐字\r\n'
          '[5000,1000]<0,300,0>再<300,300,0>见\r\n';
      final doc = parseLyric(raw);

      expect(doc.wordLevel, isTrue);
      expect(doc.lines.length, 3);
      expect(doc.lines[0].text, '你好呀');
      expect(doc.lines[0].time, 1.0);
      expect(doc.lines[0].end, 2.5);
      expect(doc.lines[0].words!.length, 3);
      expect(doc.lines[0].words![0].time, 1.0);
      expect(doc.lines[0].words![0].end, 1.5);
      expect(doc.lines[0].words![1].time, 1.5);
      expect(doc.lines[1].text, '世界');
      expect(doc.lines[1].time, 3.0);
      expect(doc.lines[1].end, 4.0);
      expect(doc.lines[2].text, '再见');
      expect(doc.lines[2].time, 5.0);
    });

    test('乱序行会排序，时长为 0 的字用下一个字/行时长兜底', () {
      const raw =
          '[3000,1000]<0,500,0>后\r\n'
          '[1000,2000]<0,0,0>前<800,200,0>中<1200,300,0>尾';
      final doc = parseKrc(raw);
      expect(doc.lines.map((line) => line.text).toList(), <String>['前中尾', '后']);
      final words = doc.lines.first.words!;
      expect(words[0].time, 1.0);
      expect(words[0].end, 1.8);
      expect(words[1].time, 1.8);
      expect(words[1].end, 2.0);
      expect(words[2].end, 2.5);
    });

    test('零时长且没有下一个字时用行时长；行尾长于最后一个字时取行尾', () {
      const raw = '[0,4000]<0,500,0>甲<500,0,0>乙';
      final doc = parseKrc(raw);
      final words = doc.lines.single.words!;
      expect(words.last.time, 0.5);
      expect(words.last.end, 4.0);
      expect(doc.lines.single.end, 4.0);
    });

    test('空正文与空词跳过，不会生成空行', () {
      const raw = '[0,1000]没有标记\n[1000,1000]<0,500,0>  \n[2000,1000]<0,500,0>嗨';
      final doc = parseKrc(raw);
      expect(doc.lines.length, 1);
      expect(doc.lines.single.text, '嗨');
    });

    test('isKrc 不把普通 LRC 误判为 KRC', () {
      expect(isKrc('[00:01.00]你好'), isFalse);
      expect(isKrc('\uFEFF[0,1000]<0,500,0>你'), isTrue);
    });

    test('activeIndexAt 使用 position + offset 并二分定位', () {
      const raw =
          '[0,1000]<0,1000,0>一\n[2000,1000]<0,1000,0>二\n[5000,1000]<0,1000,0>三';
      final doc = parseKrc(raw);
      expect(doc.activeIndexAt(-0.1), -1);
      expect(doc.activeIndexAt(0), 0);
      expect(doc.activeIndexAt(1.99), 0);
      expect(doc.activeIndexAt(2), 1);
      expect(doc.activeIndexAt(4.9), 1);
      expect(doc.activeIndexAt(5), 2);
      expect(doc.activeIndexAt(20), 2);
      // 正偏移 = 歌词提前，负偏移 = 歌词延后。
      expect(doc.activeIndexAt(1.5, offset: 0.6), 1);
      expect(doc.activeIndexAt(2.5, offset: -0.6), 0);
      // 非法位置按 0 秒处理，不会出现越界或负索引。
      expect(doc.activeIndexAt(double.nan), 0);
      expect(const LyricDocument.empty().activeIndexAt(10), -1);
    });

    test('wordProgress 覆盖唱前、唱中、唱后与零时长', () {
      const word = LyricWord(time: 2, end: 4, text: '哎');
      expect(LyricDocument.wordProgress(word, 1.9), 0);
      expect(LyricDocument.wordProgress(word, 2.0), 0);
      expect(LyricDocument.wordProgress(word, 3.0), 0.5);
      expect(LyricDocument.wordProgress(word, 4.0), 1);
      expect(LyricDocument.wordProgress(word, 9.0), 1);
      expect(
        LyricDocument.wordProgress(
          const LyricWord(time: 2, end: 2, text: ' '),
          1.9,
        ),
        0,
      );
      expect(
        LyricDocument.wordProgress(
          const LyricWord(time: 2, end: 2, text: ' '),
          2.0,
        ),
        1,
      );
    });
  });

  group('YRC 解析', () {
    test('识别绝对时间戳的逐字歌词并保留词级信息', () {
      const raw =
          '[ti:稻香]\r\n'
          '[0,1000](0,1000,0) 作词 : 方文山\r\n'
          '[21590,4280](21590,380,0)素(21970,230,0)胚(22200,180,0) (22380,200,0)稻(22580,200,0)香\r\n'
          '[26000,1500](26000,500,0)世(26500,500,0)界\r\n';
      final doc = parseLyric(raw);

      expect(doc.wordLevel, isTrue);
      expect(isYrc(raw), isTrue);
      expect(doc.lines.length, 3);
      expect(doc.lines[0].text, '作词 : 方文山');
      expect(doc.lines[1].text, '素胚 稻香');
      expect(doc.lines[1].time, 21.59);
      expect(doc.lines[1].words!.length, 5);
      expect(doc.lines[1].words![0].time, 21.59);
      expect(doc.lines[1].words![0].end, 21.97);
      expect(doc.lines[1].words![1].time, 21.97);
      expect(doc.lines[1].words![1].end, 22.2);
      expect(doc.lines[1].words![3].time, 22.38);
      expect(doc.lines[1].words![3].end, 22.58);
      expect(doc.lines[1].end, 25.87, reason: '行尾取行时长 21590+4280');
      expect(doc.lines[2].time, 26.0);
      expect(doc.lines[2].end, 27.5);
    });

    test('显式 format 与自动识别一致，乱序行排序，空行跳过', () {
      const raw =
          '[5000,1000](5000,500,0)后\r\n'
          '[1000,1500](1000,0,0)前(2500,400,0)中\r\n'
          '[9000,1000]没有逐字\r\n';
      final auto = parseLyric(raw);
      final explicit = parseLyric(raw, format: 'yrc');
      expect(auto.wordLevel, isTrue);
      expect(explicit.wordLevel, isTrue);
      expect(auto.lines.map((line) => line.text).toList(), <String>['前中', '后']);
      expect(explicit.lines.map((line) => line.text).toList(), <String>[
        '前中',
        '后',
      ]);
      final first = explicit.lines.first;
      expect(first.words!.first.time, 1.0);
      expect(first.words!.first.end, 2.5, reason: '零时长取下一个字起点');
      expect(first.words!.last.end, 2.9);
      expect(first.end, 2.9);
    });

    test('isYrc 不误判 LRC / KRC，未知 format 仍按内容识别', () {
      expect(isYrc('[00:01.00]你好'), isFalse);
      expect(isYrc('[0,1000]<0,500,0>你'), isFalse);
      expect(isYrc('\uFEFF[0,1000](0,500,0)你'), isTrue);
      final doc = parseLyric('[0,1000](0,500,0)你', format: 'ttml');
      expect(doc.wordLevel, isTrue);
      expect(doc.lines.single.text, '你');
      expect(parseLyric('[0,1000](0,500,0)你', format: 'lrc').isEmpty, isTrue);
    });
  });

  group('QRC 解析', () {
    test('识别空格后带绝对时间的词标记，行尾超出时取最后一个词', () {
      const raw =
          '[ti:稻香]\r\n'
          '[0,1730]稻(0,552)香(552,552) (1104,552)-(1656,552) (2208,552)周(2760,552)杰(3312,552)伦(3864,552)\r\n'
          '[5000,2000]你(5000,500)好(5500,0)世(6000,500)界(6500,500)\r\n';
      final doc = parseLyric(raw);

      expect(doc.wordLevel, isTrue);
      expect(isQrc(raw), isTrue);
      expect(doc.lines.length, 2);
      expect(doc.lines[0].text, '稻香 - 周杰伦');
      expect(doc.lines[0].time, 0.0);
      expect(doc.lines[0].end, 4.416, reason: '行时长 1730ms 短于末词 4416ms');
      expect(doc.lines[0].words!.map((word) => word.text).toList(), <String>[
        '稻',
        '香',
        ' ',
        '-',
        ' ',
        '周',
        '杰',
        '伦',
      ]);
      expect(doc.lines[0].words![0].time, 0.0);
      expect(doc.lines[0].words![0].end, 0.552);
      expect(doc.lines[0].words![1].time, 0.552);
      expect(doc.lines[0].words![1].end, 1.104);
      final second = doc.lines[1];
      expect(second.words![1].time, 5.5);
      expect(second.words![1].end, 6.0, reason: '零时长且下一个字更晚，取下一个字起点');
      expect(second.end, 7.0);
    });

    test('显式 format、乱序排序与空行跳过', () {
      const raw =
          '[3000,1000]后(3000,500)\r\n'
          '[1000,1200]前(1000,400)中(1400,300)\r\n'
          '[9000,1000]没有标记\r\n';
      final auto = parseLyric(raw);
      final explicit = parseLyric(raw, format: 'qrc');
      expect(auto.lines.map((line) => line.text).toList(), <String>['前中', '后']);
      expect(explicit.lines.map((line) => line.text).toList(), <String>[
        '前中',
        '后',
      ]);
      expect(auto.lines.first.words!.length, 2);
      expect(explicit.lines.first.end, 2.2);
    });

    test('isQrc 不误判 LRC / KRC / YRC，且强制 lrc 时不解析逐字', () {
      expect(isQrc('[00:01.00]你好'), isFalse);
      expect(isQrc('[0,1000]<0,500,0>你'), isFalse);
      expect(isQrc('[0,1000](0,500,0)你'), isFalse);
      expect(isQrc('\uFEFF[0,1000]你(0,500)'), isTrue);
      expect(parseLyric('[0,1000]你(0,500)', format: 'lrc').isEmpty, isTrue);
    });
  });

  group('格式兜底与偏移一致性', () {
    test('normalizeLyricFormat 只认已知格式，parseLyricResilient 在声明格式不匹配时自动识别兜底', () {
      expect(normalizeLyricFormat(' YRC '), 'yrc');
      expect(normalizeLyricFormat('lrc'), 'lrc');
      expect(normalizeLyricFormat('ttml'), isNull);
      expect(normalizeLyricFormat(null), isNull);

      const yrc = '[1000,1500](1000,500,0)你(1500,500,0)好';
      // 严格模式仍尊重显式 lrc；宽容模式在解析为空时回退到自动识别，避免整首歌词消失。
      expect(parseLyric(yrc, format: 'lrc').isEmpty, isTrue);
      final recovered = parseLyricResilient(yrc, format: 'lrc');
      expect(recovered.wordLevel, isTrue);
      expect(recovered.lines.single.text, '你好');
      expect(
        parseLyricResilient('[00:01.00]整行', format: 'qrc').lines.single.text,
        '整行',
      );
      expect(parseLyricResilient(yrc, format: 'yrc').wordLevel, isTrue);
    });

    test('KRC / YRC / QRC 使用 position + offset 的行定位与逐字进度一致', () {
      final docs = <String, LyricDocument>{
        'krc': parseLyric(
          '[1000,2000]<0,500,0>甲<500,500,0>乙\n[3000,1000]<0,500,0>丙',
          format: 'krc',
        ),
        'yrc': parseLyric(
          '[1000,2000](1000,500,0)甲(1500,500,0)乙\n[3000,1000](3000,500,0)丙',
          format: 'yrc',
        ),
        'qrc': parseLyric(
          '[1000,2000]甲(1000,500)乙(1500,500)\n[3000,1000]丙(3000,500)',
          format: 'qrc',
        ),
      };
      for (final entry in docs.entries) {
        final doc = entry.value;
        expect(doc.wordLevel, isTrue, reason: entry.key);
        expect(doc.lines.map((line) => line.text).toList(), <String>[
          '甲乙',
          '丙',
        ]);
        // 正偏移 = 歌词提前：2.5s 处加 0.6s 偏移进入第二行；负偏移回到第一行。
        expect(doc.activeIndexAt(2.5, offset: 0.6), 1, reason: entry.key);
        expect(doc.activeIndexAt(2.5, offset: -0.6), 0, reason: entry.key);
        // 两个字都按同一个 cursor = position + offset 算进度。
        final first = doc.lines.first.words!;
        expect(
          LyricDocument.wordProgress(first[0], 1.0 + 0.25),
          0.5,
          reason: entry.key,
        );
        expect(
          LyricDocument.wordProgress(first[1], 1.0 + 0.25),
          0.0,
          reason: entry.key,
        );
      }
    });
  });
}
