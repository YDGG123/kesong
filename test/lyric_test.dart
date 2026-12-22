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
}
