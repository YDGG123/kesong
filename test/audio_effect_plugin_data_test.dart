import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/features/audio_effects/audio_effect_autoeq.dart';
import 'package:kesong/features/audio_effects/audio_effect_plugin_data.dart';

Map<String, Object?> _curve({
  List<Object?>? bands,
  num preamp = 0,
  num bass = 0,
  num treble = 0,
  num width = 1,
}) => <String, Object?>{
  'preampDb': preamp,
  'autoPreamp': true,
  'bands': bands ?? List<Object?>.filled(10, 0),
  'bassDb': bass,
  'trebleDb': treble,
  'stereoWidth': width,
  'limiter': true,
};

Map<String, Object?> _correction({
  String id = 'hifiman-edition-xs',
  String name = 'HiFiMAN Edition XS',
  num preamp = -6.7,
  String type = 'over-ear',
}) => <String, Object?>{
  'id': id,
  'name': name,
  'brand': 'HiFiMAN',
  'type': type,
  'preampDb': preamp,
  'filters': [
    {'type': 'LSC', 'fcHz': 105, 'gainDb': 4, 'q': 0.71},
    {'type': 'PK', 'fcHz': 1800, 'gainDb': -2, 'q': 1.4},
    {'type': 'HSC', 'fcHz': 10000, 'gainDb': -1, 'q': 0.71},
  ],
};

Map<String, Object?> _payload({
  List<Object?>? packs,
  List<Object?>? corrections,
}) => <String, Object?>{
  'format': kAudioEffectPluginDataFormat,
  'version': kAudioEffectPluginDataVersion,
  'presets':
      packs ??
      <Object?>[
        <String, Object?>{
          'pack': '音乐工作室包',
          'items': [
            {'name': '深夜人声', 'curve': _curve()},
            {'name': '录音棚', 'curve': _curve(preamp: -1)},
          ],
        },
        <String, Object?>{
          'pack': '驾驶与通勤包',
          'items': [
            {'name': '车载清晰', 'curve': _curve(bass: 1.5)},
          ],
        },
      ],
  'headphoneCorrections': corrections ?? <Object?>[_correction()],
};

AudioEffectPluginDataParseResult _parse(Object? payload) {
  return parseAudioEffectPluginData(
    jsonEncode(payload),
    pluginId: 'autoeq-extended',
    pluginName: 'AutoEq 扩展包',
    pluginVersion: '1.2.0',
  );
}

void main() {
  group('插件音效数据解析', () {
    test('合法数据：预设包、曲线与耳机校正统计正确', () {
      final result = _parse(_payload());
      expect(result.isValid, isTrue, reason: result.error);
      final data = result.data!;
      expect(data.pluginId, 'autoeq-extended');
      expect(data.pluginName, 'AutoEq 扩展包');
      expect(data.pluginVersion, '1.2.0');
      expect(data.packs, hasLength(2));
      expect(data.presetCount, 3);
      expect(data.hasPresets, isTrue);
      expect(data.isEmpty, isFalse);
      expect(data.packs.first.name, '音乐工作室包');
      expect(data.packs.first.presets.first.name, '深夜人声');
      expect(
        data.packs.first.presets.first.id,
        startsWith('plugin:autoeq-extended:'),
      );
      expect(data.corrections, hasLength(1));
      final correction = data.corrections.single;
      expect(correction.id, 'plugin:autoeq-extended:hifiman-edition-xs');
      expect(correction.source, AudioEffectCorrectionSource.plugin);
      expect(correction.pluginId, 'autoeq-extended');
      expect(correction.pluginName, 'AutoEq 扩展包');
      expect(correction.pluginVersion, '1.2.0');
      expect(correction.filters, hasLength(3));
    });

    test('省略 id 的耳机校正自动生成稳定 id，且支持无预设', () {
      final payload = _payload(
        packs: <Object?>[],
        corrections: [_correction()..remove('id')],
      );
      final result = _parse(payload);
      expect(result.isValid, isTrue, reason: result.error);
      expect(result.data!.presetCount, 0);
      expect(result.data!.hasPresets, isFalse);
      expect(
        result.data!.corrections.single.id,
        'plugin:autoeq-extended:item-1',
      );
    });

    test('文件和结构错误返回具体原因', () {
      expect(
        parseAudioEffectPluginData(
          '   ',
          pluginId: 'p',
          pluginName: 'P',
          pluginVersion: '1.0.0',
        ).error,
        contains('为空'),
      );
      expect(
        parseAudioEffectPluginData(
          '{bad',
          pluginId: 'p',
          pluginName: 'P',
          pluginVersion: '1.0.0',
        ).error,
        contains('不是合法 JSON'),
      );
      expect(
        _parse(_payload()..['format'] = 'other').error,
        contains('不是可颂音乐插件音效格式'),
      );
      expect(
        _parse(_payload()..['version'] = 2).error,
        contains('不支持的插件音效数据版本'),
      );
      expect(
        _parse(_payload(packs: <Object?>[], corrections: <Object?>[])).error,
        contains('没有提供任何音效数据'),
      );
      expect(
        _parse(_payload()..['presets'] = 'bad').error,
        contains('presets 必须是数组'),
      );
      expect(
        _parse(_payload()..['headphoneCorrections'] = 'bad').error,
        contains('headphoneCorrections 必须是数组'),
      );
      expect(
        parseAudioEffectPluginData(
          'x' * (kAudioEffectPluginDataMaxBytes + 1),
          pluginId: 'p',
          pluginName: 'P',
          pluginVersion: '1.0.0',
        ).error,
        contains('256 KB'),
      );
    });

    test('预设包与曲线边界校验', () {
      expect(
        _parse(
          _payload(
            packs: [
              <String, Object?>{
                'pack': '',
                'items': [
                  {'name': '预设', 'curve': _curve()},
                ],
              },
            ],
          ),
        ).error,
        contains('缺少名称'),
      );
      expect(
        _parse(
          _payload(
            packs: [
              {
                'pack': 'x' * 33,
                'items': [
                  {'name': '预设', 'curve': _curve()},
                ],
              },
            ],
          ),
        ).error,
        contains('最多 32 个字符'),
      );
      expect(
        _parse(
          _payload(
            packs: [
              {
                'pack': 'A',
                'items': [
                  {'name': '预设', 'curve': _curve()},
                ],
              },
              {
                'pack': 'a',
                'items': [
                  {'name': '预设', 'curve': _curve()},
                ],
              },
            ],
          ),
        ).error,
        contains('预设包名称重复'),
      );
      expect(
        _parse(
          _payload(
            packs: [
              {'pack': 'A', 'items': <Object?>[]},
            ],
          ),
        ).error,
        contains('缺少预设'),
      );
      expect(
        _parse(
          _payload(
            packs: [
              {
                'pack': 'A',
                'items': [
                  {'name': 'X', 'curve': _curve()},
                  {'name': 'x', 'curve': _curve()},
                ],
              },
            ],
          ),
        ).error,
        contains('同名预设'),
      );
      expect(
        _parse(
          _payload(
            packs: [
              {
                'pack': 'A',
                'items': [
                  {
                    'name': 'X',
                    'curve': _curve(bands: List<Object?>.filled(9, 0)),
                  },
                ],
              },
            ],
          ),
        ).error,
        contains('10 段均衡数据'),
      );
      expect(
        _parse(
          _payload(
            packs: [
              {
                'pack': 'A',
                'items': [
                  {
                    'name': 'X',
                    'curve': _curve(
                      bands: [...List<Object?>.filled(9, 0), 12.5],
                    ),
                  },
                ],
              },
            ],
          ),
        ).error,
        contains('超出范围'),
      );
      expect(
        _parse(
          _payload(
            packs: [
              {
                'pack': 'A',
                'items': [
                  {'name': 'X', 'curve': _curve(width: -0.1)},
                ],
              },
            ],
          ),
        ).error,
        contains('超出范围'),
      );
    });

    test('超过 16 个预设包 / 64 个预设时拦截', () {
      final packs = <Object?>[];
      for (var i = 0; i < 17; i += 1) {
        packs.add({
          'pack': '包$i',
          'items': [
            {'name': '预设', 'curve': _curve()},
          ],
        });
      }
      expect(_parse(_payload(packs: packs)).error, contains('预设包最多 16 个'));

      final many = <Object?>[];
      for (var p = 0; p < 8; p += 1) {
        final items = <Object?>[];
        for (var i = 0; i < 9; i += 1) {
          items.add({'name': 'P$i', 'curve': _curve()});
        }
        many.add({'pack': '包$p', 'items': items});
      }
      expect(_parse(_payload(packs: many)).error, contains('预设总数最多 64 个'));
    });

    test('耳机校正 id / 名称 / 参数错误', () {
      expect(
        _parse(_payload(corrections: [_correction()..['id'] = 'bad/id'])).error,
        contains('不能包含'),
      );
      expect(
        _parse(_payload(corrections: [_correction()..['id'] = 'x' * 65])).error,
        contains('最多 64 个字符'),
      );
      expect(
        _parse(
          _payload(
            corrections: [
              _correction(),
              _correction(name: '另一款'),
            ],
          ),
        ).error,
        contains('id 重复'),
      );
      expect(
        _parse(_payload(corrections: [_correction(name: 'x' * 33)])).error,
        contains('最多 32 个字符'),
      );
      expect(
        _parse(_payload(corrections: [_correction(preamp: 1)])).error,
        contains('预衰减'),
      );
      final badFilters = _correction();
      badFilters['filters'] = [
        {'type': 'LS', 'fcHz': 100, 'gainDb': 1, 'q': 1},
      ];
      expect(
        _parse(_payload(corrections: [badFilters])).error,
        contains('不支持的滤波器类型'),
      );
    });

    test('耳机校正最多 200 条', () {
      final many = <Object?>[];
      for (var i = 0; i < 201; i += 1) {
        many.add(_correction(id: 'hp-$i', name: '耳机 $i'));
      }
      expect(_parse(_payload(corrections: many)).error, contains('最多 200 条'));
    });
  });
}
