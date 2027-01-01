import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/features/player/data/audio_format_guard.dart';

void main() {
  group('encryptedAudioFormat', () {
    test('识别 QQ mgg / mflac / qmc 及常见加密后缀', () {
      expect(
        encryptedAudioFormat(url: 'https://aqqmusic.tc.qq.com/a.mgg'),
        'mgg',
      );
      expect(
        encryptedAudioFormat(url: 'https://aqqmusic.tc.qq.com/a.MGG?guid=1'),
        'mgg',
      );
      expect(
        encryptedAudioFormat(url: 'https://aqqmusic.tc.qq.com/a.mflac?guid=1'),
        'mflac',
      );
      expect(
        encryptedAudioFormat(url: 'https://example.com/a.QMC0FLAC'),
        'qmc0flac',
      );
      expect(encryptedAudioFormat(url: 'https://example.com/a.ncm'), 'ncm');
      expect(encryptedAudioFormat(url: 'https://example.com/a.kgm'), 'kgm');
    });

    test('优先采用声明的 format（大写、带点也能识别）', () {
      expect(
        encryptedAudioFormat(url: 'https://example.com/a.mp3', format: 'MGG'),
        'mgg',
      );
      expect(
        encryptedAudioFormat(url: 'https://example.com/a', format: '.NCM'),
        'ncm',
      );
      expect(
        encryptedAudioFormat(url: 'https://example.com/a.mflac', format: 'mp3'),
        'mflac',
      );
      expect(
        encryptedAudioFormat(url: 'https://example.com/a.mgg', format: 'flac'),
        'mgg',
      );
    });

    test('普通格式与目录名不误判', () {
      expect(
        encryptedAudioFormat(
          url: 'https://example.com/song.mp3',
          format: 'mp3',
        ),
        '',
      );
      expect(
        encryptedAudioFormat(
          url: 'https://example.com/mgg/song.flac?x=1',
          format: 'flac',
        ),
        '',
      );
      expect(
        encryptedAudioFormat(
          url: 'https://example.com/a.m4a?token=mgg.mflac',
          format: 'm4a',
        ),
        '',
      );
      expect(encryptedAudioFormat(url: 'https://example.com/'), '');
      expect(encryptedAudioFormat(url: 'https://example.com/a'), '');
    });
  });
}
