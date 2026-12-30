import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/features/audio_effects/audio_effect_autoeq.dart';
import 'package:kesong/features/audio_effects/audio_effect_autoeq_builtin.dart';

const _sampleParametricEq = '''
# AutoEq sample
Preamp: -6.2 dB
Filter 1: ON LSC Fc 105 Hz Gain 5.5 dB Q 0.71
Filter 2: ON PK Fc 840 Hz Gain -1.2 dB Q 1.9
Filter 3: ON HSC Fc 10000 Hz Gain -1.5 dB Q 0.71
''';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ParametricEQ 文本解析', () {
    test('解析 Preamp 与 PK / LSC / HSC 参数', () {
      final result = parseAudioEffectAutoEqInput(_sampleParametricEq);
      expect(result.isValid, isTrue, reason: result.error);
      final draft = result.draft!;
      expect(draft.preampDb, -6.2);
      expect(draft.name, isNull);
      expect(draft.type, AudioEffectHeadphoneType.overEar);
      expect(draft.filters, hasLength(3));
      expect(draft.filters[0].type, AudioEffectFilterType.lowShelf);
      expect(draft.filters[0].fcHz, 105);
      expect(draft.filters[0].gainDb, 5.5);
      expect(draft.filters[0].q, 0.71);
      expect(draft.filters[1].type, AudioEffectFilterType.peak);
      expect(draft.filters[1].gainDb, -1.2);
      expect(draft.filters[2].type, AudioEffectFilterType.highShelf);
    });

    test('忽略 BOM、空行和行内注释，允许无小数的号码', () {
      const raw =
          '\uFEFF# comment\n\nPreamp: -3 dB\n\n'
          'Filter 1: ON PK Fc 100 Hz Gain 2 dB Q 1\n'
          'Filter 2: ON PK Fc 250 Hz Gain -2.5 dB Q 1.2 # boost fix\n';
      final result = parseAudioEffectAutoEqInput(raw);
      expect(result.isValid, isTrue, reason: result.error);
      expect(result.draft!.preampDb, -3);
      expect(result.draft!.filters, hasLength(2));
      expect(result.draft!.filters.last.fcHz, 250);
    });

    test('空内容、GraphicEQ、缺 Preamp、缺滤波器、缺 Q 都给出具体原因', () {
      expect(parseAudioEffectAutoEqInput('   ').error, contains('请粘贴'));
      expect(
        parseAudioEffectAutoEqInput('GraphicEQ: 20 -1.2; 100 -0.5; 1000 0.0')
            .error,
        contains('GraphicEQ'),
      );
      expect(
        parseAudioEffectAutoEqInput('Filter 1: ON PK Fc 100 Hz Gain 2 dB Q 1')
            .error,
        contains('缺少 Preamp'),
      );
      expect(
        parseAudioEffectAutoEqInput('Preamp: -3 dB').error,
        contains('至少需要 1 段'),
      );
      expect(
        parseAudioEffectAutoEqInput(
          'Preamp: -3 dB\nFilter 1: ON PK Fc 100 Hz Gain 2 dB',
        ).error,
        contains('缺少有效的 Q 值'),
      );
    });

    test('超过 10 段、OFF 行、重复序号、不支持类型、无法识别的行', () {
      final eleven = StringBuffer('Preamp: -6 dB\n');
      for (var i = 1; i <= 11; i += 1) {
        eleven.writeln('Filter $i: ON PK Fc ${100 * i} Hz Gain 1 dB Q 1');
      }
      expect(
        parseAudioEffectAutoEqInput(eleven.toString()).error,
        contains('最多支持 10 段'),
      );
      expect(
        parseAudioEffectAutoEqInput(
          'Preamp: -3 dB\nFilter 1: OFF PK Fc 100 Hz Gain 2 dB Q 1',
        ).error,
        contains('仅支持启用（ON）'),
      );
      expect(
        parseAudioEffectAutoEqInput(
          'Preamp: -3 dB\nFilter 1: ON PK Fc 100 Hz Gain 2 dB Q 1\n'
          'Filter 1: ON PK Fc 200 Hz Gain 1 dB Q 1',
        ).error,
        contains('序号重复'),
      );
      expect(
        parseAudioEffectAutoEqInput(
          'Preamp: -3 dB\nFilter 1: ON LS Fc 100 Hz Gain 2 dB Q 1',
        ).error,
        contains('不支持的滤波器类型：LS'),
      );
      expect(
        parseAudioEffectAutoEqInput(
          'Preamp: -3 dB\nFilter 1: ON PK Fc 100 Hz Gain 2 dB Q 1\nhello',
        ).error,
        contains('无法识别的行'),
      );
    });

    test('数值边界：Fc / Gain / Q / Preamp', () {
      String text(String preamp, String fc, String gain, String q) =>
          'Preamp: $preamp dB\nFilter 1: ON PK Fc $fc Hz Gain $gain dB Q $q';
      expect(
        parseAudioEffectAutoEqInput(text('0', '20', '-18', '0.1')).isValid,
        isTrue,
      );
      expect(
        parseAudioEffectAutoEqInput(text('-24', '20000', '18', '20')).isValid,
        isTrue,
      );
      expect(
        parseAudioEffectAutoEqInput(text('0.1', '100', '1', '1')).error,
        contains('预衰减'),
      );
      expect(
        parseAudioEffectAutoEqInput(text('-25', '100', '1', '1')).error,
        contains('预衰减'),
      );
      expect(
        parseAudioEffectAutoEqInput(text('-3', '19.9', '1', '1')).error,
        contains('中心频率'),
      );
      expect(
        parseAudioEffectAutoEqInput(text('-3', '20001', '1', '1')).error,
        contains('中心频率'),
      );
      expect(
        parseAudioEffectAutoEqInput(text('-3', '100', '18.1', '1')).error,
        contains('增益'),
      );
      expect(
        parseAudioEffectAutoEqInput(text('-3', '100', '-18.1', '1')).error,
        contains('增益'),
      );
      expect(
        parseAudioEffectAutoEqInput(text('-3', '100', '1', '0.09')).error,
        contains('Q 值'),
      );
      expect(
        parseAudioEffectAutoEqInput(text('-3', '100', '1', '20.1')).error,
        contains('Q 值'),
      );
      expect(
        parseAudioEffectAutoEqInput(
          'Preamp: -3 dB\nFilter 1: ON PK Fc NaN Hz Gain 1 dB Q 1',
        ).error,
        isNotNull,
      );
    });
  });

  group('可颂耳机校正 JSON 编解码', () {
    test('编码后能原样解析，包含品牌与类型', () {
      final encoded = encodeAudioEffectAutoEqShare(
        name: 'Sony WH-1000XM5',
        brand: 'Sony',
        type: AudioEffectHeadphoneType.overEar,
        preampDb: -6.2,
        filters: [
          const AudioEffectAutoEqFilter(
            type: AudioEffectFilterType.lowShelf,
            fcHz: 105,
            gainDb: 5.5,
            q: 0.71,
          ),
          const AudioEffectAutoEqFilter(
            type: AudioEffectFilterType.peak,
            fcHz: 840,
            gainDb: -1.2,
            q: 1.9,
          ),
        ],
      );
      final decoded = jsonDecode(encoded) as Map<String, dynamic>;
      expect(decoded['format'], kAudioEffectAutoEqShareFormat);
      expect(decoded['version'], kAudioEffectAutoEqShareVersion);
      final result = parseAudioEffectAutoEqInput(encoded);
      expect(result.isValid, isTrue, reason: result.error);
      expect(result.draft!.name, 'Sony WH-1000XM5');
      expect(result.draft!.brand, 'Sony');
      expect(result.draft!.type, AudioEffectHeadphoneType.overEar);
      expect(result.draft!.filters, hasLength(2));
      expect(result.draft!.filters.first.type, AudioEffectFilterType.lowShelf);
    });

    test('JSON 格式 / 版本 / 字段错误有明确原因', () {
      Map<String, Object?> valid() => <String, Object?>{
        'format': kAudioEffectAutoEqShareFormat,
        'version': kAudioEffectAutoEqShareVersion,
        'name': 'Test',
        'preampDb': -3,
        'filters': [
          {'type': 'PK', 'fcHz': 100, 'gainDb': 1, 'q': 1},
        ],
      };
      expect(
        parseAudioEffectAutoEqInput('{bad json').error,
        contains('不是有效的耳机校正文件'),
      );
      expect(
        parseAudioEffectAutoEqInput(jsonEncode(valid()..['format'] = 'other'))
            .error,
        contains('不是可颂音乐耳机校正文件'),
      );
      expect(
        parseAudioEffectAutoEqInput(jsonEncode(valid()..['version'] = 99))
            .error,
        contains('不支持的耳机校正版本'),
      );
      expect(
        parseAudioEffectAutoEqInput(jsonEncode(valid()..['version'] = '1'))
            .error,
        contains('缺少版本信息'),
      );
      expect(
        parseAudioEffectAutoEqInput(jsonEncode(valid()..['name'] = '   '))
            .error,
        contains('名称不能为空'),
      );
      expect(
        parseAudioEffectAutoEqInput(jsonEncode(valid()..['name'] = 'x' * 33))
            .error,
        contains('最多 32 个字符'),
      );
      expect(
        parseAudioEffectAutoEqInput(jsonEncode(valid()..['filters'] = []))
            .error,
        contains('至少需要 1 段'),
      );
      expect(
        parseAudioEffectAutoEqInput(jsonEncode(valid()..['type'] = 'speaker'))
            .error,
        contains('耳机类型'),
      );
      final long = StringBuffer('x');
      final huge = 'x' * (kAudioEffectAutoEqImportMaxChars + 1);
      expect(parseAudioEffectAutoEqInput(huge).error, contains('过大'));
      expect(long.toString(), isNotEmpty);
    });

    test('导出文件名只保留安全字符并限制长度', () {
      expect(
        buildAudioEffectAutoEqExportFileName('Sony WH-1000XM5'),
        'kesong-headphone-Sony_WH-1000XM5.json',
      );
      expect(
        buildAudioEffectAutoEqExportFileName('  a/b:c*?  '),
        'kesong-headphone-a_b_c.json',
      );
      expect(
        buildAudioEffectAutoEqExportFileName(''),
        'kesong-headphone-correction.json',
      );
      final long = buildAudioEffectAutoEqExportFileName('a' * 80);
      expect(long.length, lessThan(80));
    });
  });

  group('内置 AutoEq 数据', () {
    test('24 款耳机数据全部合法、不重复且可离线加载', () async {
      final raw = await rootBundle.loadString(kBuiltInAudioEffectAutoEqAsset);
      final metadata = jsonDecode(raw) as Map<String, dynamic>;
      expect(metadata['license'], 'MIT License');
      expect(metadata['source'], contains('AutoEq'));
      final parsed = parseBuiltInAutoEqCorrections(raw);
      expect(parsed, hasLength(24));
      final ids = parsed.map((item) => item.id).toSet();
      final names = parsed.map((item) => item.name).toSet();
      expect(ids, hasLength(24));
      expect(names, hasLength(24));
      for (final item in parsed) {
        expect(item.id, startsWith('builtin:'));
        expect(item.source, AudioEffectCorrectionSource.builtIn);
        expect(item.preampDb, lessThanOrEqualTo(0));
        expect(item.preampDb, greaterThanOrEqualTo(-24));
        expect(item.filters.length, inInclusiveRange(1, 10));
        for (final filter in item.filters) {
          expect(filter.fcHz, inInclusiveRange(20, 20000));
          expect(filter.gainDb, inInclusiveRange(-18, 18));
          expect(filter.q, inInclusiveRange(0.1, 20));
        }
      }
      expect(parsed.any((item) => item.name == 'Sony WH-1000XM5'), isTrue);
      expect(
        parsed.where((item) => item.type == AudioEffectHeadphoneType.overEar),
        hasLength(14),
      );
      expect(
        parsed.where((item) => item.type == AudioEffectHeadphoneType.inEar),
        hasLength(10),
      );

      final loaded = await loadBuiltInAudioEffectAutoEqCorrections();
      expect(loaded, hasLength(24));
      expect(loaded.first.id, startsWith('builtin:'));
    });

    test('内置数据格式错误或条目非法会抛出 FormatException', () {
      expect(
        () => parseBuiltInAutoEqCorrections('not json'),
        throwsFormatException,
      );
      expect(
        () => parseBuiltInAutoEqCorrections(
          jsonEncode({
            'format': kBuiltInAudioEffectAutoEqFormat,
            'version': 1,
            'items': [
              {
                'id': 'x',
                'name': 'Bad',
                'preampDb': -3,
                'filters': [
                  {'type': 'LS', 'fcHz': 100, 'gainDb': 1, 'q': 1},
                ],
              },
            ],
          }),
        ),
        throwsFormatException,
      );
    });
  });
}
