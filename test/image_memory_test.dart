import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:kesong/app/state/app_settings.dart';
import 'package:kesong/app/theme/theme.dart';
import 'package:kesong/app/theme/tokens.dart';
import 'package:kesong/core/widgets/kesong_image_cache.dart';
import 'package:kesong/core/widgets/kesong_logo_mark.dart';
import 'package:kesong/core/widgets/kesong_mascot.dart';
import 'package:kesong/core/widgets/kesong_network_image.dart';
import 'package:kesong/core/widgets/kesong_playlist_cover.dart';
import 'package:kesong/features/player/widgets/cover_art.dart';

import 'image_test_helpers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('全局图片缓存上限收紧到 32MB / 300 张', () {
    final cache = ImageCache();
    configureKesongImageCache(cache);
    expect(cache.maximumSize, kKesongImageCacheMaxEntries);
    expect(cache.maximumSizeBytes, kKesongImageCacheMaxBytes);
    expect(kKesongImageCacheMaxEntries, 300);
    expect(kKesongImageCacheMaxBytes, 32 * 1024 * 1024);
    cache.clear();
  });

  test('按显示尺寸包装 ResizeImage，非法尺寸回退到 1', () {
    const raw = KesongNetworkImageProvider('https://example.com/a.jpg');
    final provider = kesongSizedImageProvider(raw, width: 42.2, height: 42.2);
    expect(provider, isA<ResizeImage>());
    final resized = provider as ResizeImage;
    expect(resized.imageProvider, same(raw));
    expect(resized.width, 43);
    expect(resized.height, 43);
    expect(resized.policy, ResizeImagePolicy.fit);
    expect(resized.useLogicalSize, isTrue);
    expect(resized.allowUpscaling, isFalse);

    final invalid = kesongSizedImageProvider(
      raw,
      width: double.nan,
      height: -3,
    ) as ResizeImage;
    expect(invalid.width, 1);
    expect(invalid.height, 1);
  });

  test('大封面统一按 256 逻辑像素解码，小封面保持显示尺寸', () {
    expect(kesongCoverDecodeSide(42), 42);
    expect(kesongCoverDecodeSide(95.9), 95.9);
    expect(kesongCoverDecodeSide(96), 256);
    expect(kesongCoverDecodeSide(248), 256);
    expect(kesongCoverDecodeSide(double.infinity), 256);
    expect(kesongCoverDecodeSide(0), 256);
  });

  testWidgets('封面、歌单、酥酥和 Logo 都按显示尺寸解码', (tester) async {
    Widget wrap(Widget child) => ProviderScope(
      overrides: [
        initialAppSettingsProvider.overrideWithValue(
          AppSettings(reduceMotion: true),
        ),
      ],
      child: MaterialApp(
        theme: kesongThemeFor(KesongThemeStyle.cream, Brightness.light),
        home: Scaffold(
          body: Center(child: SizedBox(width: 120, child: child)),
        ),
      ),
    );

    await tester.pumpWidget(
      wrap(const KesongCoverArt(cover: 'https://example.com/a.jpg', size: 42)),
    );
    var image = tester.widget<Image>(find.byType(Image));
    var resized = resizeImageOf(image.image)!;
    expect(resized.width, 42);
    expect(resized.height, 42);
    expect(resized.useLogicalSize, isTrue);
    expect(resized.imageProvider, isA<KesongNetworkImageProvider>());

    await tester.pumpWidget(
      wrap(const KesongCoverArt(cover: 'https://example.com/a.jpg', size: 200)),
    );
    image = tester.widget<Image>(find.byType(Image));
    resized = resizeImageOf(image.image)!;
    expect(resized.width, kKesongLargeCoverDecodeSide);
    expect(resized.height, kKesongLargeCoverDecodeSide);

    await tester.pumpWidget(
      wrap(
        const KesongPlaylistCover(
          name: '测试歌单',
          cover: 'https://example.com/playlist.jpg',
        ),
      ),
    );
    image = tester.widget<Image>(find.byType(Image));
    resized = resizeImageOf(image.image)!;
    expect(resized.width, 120);
    expect(resized.height, 120);
    expect(resized.useLogicalSize, isTrue);
    expect(resized.imageProvider, isA<KesongNetworkImageProvider>());

    await tester.pumpWidget(
      wrap(
        const KesongMascot(
          pose: KesongMascotPose.hero,
          size: 80,
          breathe: false,
        ),
      ),
    );
    image = tester.widget<Image>(find.byType(Image));
    resized = resizeImageOf(image.image)!;
    expect(resized.width, (80 * 1.15).ceil());
    expect(resized.height, (80 * 1.15).ceil());
    expect(resized.useLogicalSize, isTrue);
    expect(assetNameOf(image.image), 'assets/mascot/cream/hero.webp');

    await tester.pumpWidget(wrap(const KesongLogoMark(size: 44)));
    image = tester.widget<Image>(find.byType(Image));
    resized = resizeImageOf(image.image)!;
    expect(resized.width, 44);
    expect(resized.height, 44);
    expect(resized.useLogicalSize, isTrue);
    expect(assetNameOf(image.image), 'assets/branding/app_icon.webp');
  });
}
