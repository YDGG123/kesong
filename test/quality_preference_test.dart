import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/features/player/models/quality_preference.dart';

void main() {
  group('实际音质换算', () {
    test('按真实码率分无损/高品/标准，未知码率返回空串', () {
      expect(qualityLabelForBitrate(999000), '无损');
      expect(qualityLabelForBitrate(700000), '无损');
      expect(qualityLabelForBitrate(320000), '高品');
      expect(qualityLabelForBitrate(192000), '高品');
      expect(qualityLabelForBitrate(191000), '标准');
      expect(qualityLabelForBitrate(128000), '标准');
      expect(qualityLabelForBitrate(48000), '标准');
      expect(qualityLabelForBitrate(0), '');
      expect(qualityLabelForBitrate(null), '');
    });

    test('音质档位排序与码率阈值一致', () {
      expect(qualityRankForBitrate(999000), 3);
      expect(qualityRankForBitrate(320000), 2);
      expect(qualityRankForBitrate(128000), 1);
      expect(qualityRankForBitrate(null), 0);
    });

    test('声明档位兜底码率与分档阈值一致', () {
      expect(bitrateForQualityRank(3), 700000);
      expect(bitrateForQualityRank(2), 320000);
      expect(bitrateForQualityRank(1), 128000);
      expect(bitrateForQualityRank(0), 0);
      expect(bitrateForQualityRank(null), 0);
      expect(qualityRankForBitrate(bitrateForQualityRank(3)), 3);
      expect(qualityLabelForBitrate(bitrateForQualityRank(2)), '高品');
      expect(qualityLabelForBitrate(bitrateForQualityRank(1)), '标准');
    });
  });

  group('音质偏好', () {
    test('未知或缺失的存盘值回到高品优先（320K）', () {
      expect(
        AudioQualityPreference.fromName('lossless'),
        AudioQualityPreference.lossless,
      );
      expect(
        AudioQualityPreference.fromName('standard'),
        AudioQualityPreference.standard,
      );
      expect(
        AudioQualityPreference.fromName('loudness'),
        AudioQualityPreference.high,
      );
      expect(
        AudioQualityPreference.fromName(null),
        AudioQualityPreference.high,
      );
    });

    test('无损优先：实际只给高品/标准时提示无损不可用，达标或未知不提示', () {
      const pref = AudioQualityPreference.lossless;
      expect(pref.degradeHint(999000), isNull);
      expect(pref.degradeHint(320000), '无损不可用');
      expect(pref.degradeHint(128000), '无损不可用');
      expect(pref.degradeHint(null), isNull);
      expect(pref.degradeHint(0), isNull);
    });

    test('高品优先：320k 达标，低于 192k 才提示降级', () {
      const pref = AudioQualityPreference.high;
      expect(pref.degradeHint(999000), isNull);
      expect(pref.degradeHint(320000), isNull);
      expect(pref.degradeHint(191000), '高品不可用');
      expect(pref.degradeHint(128000), '高品不可用');
      expect(pref.degradeHint(null), isNull);
    });

    test('标准省流：有可用码率就不算降级', () {
      const pref = AudioQualityPreference.standard;
      expect(pref.degradeHint(128000), isNull);
      expect(pref.degradeHint(48000), isNull);
      expect(pref.degradeHint(null), isNull);
    });
  });
}
