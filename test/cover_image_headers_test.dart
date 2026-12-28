import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/core/widgets/kesong_image_headers.dart';

void main() {
  test('网易云图床带浏览器 UA 请求头，其他图源与异常地址不加请求头', () {
    final headers = kesongImageHeaders(
      'https://p1.music.126.net/6kRKcrtWGbjs9Y5iIaALOA==/109951167257305406.jpg?param=400y400',
    );
    expect(headers, isNotNull);
    expect(headers!['User-Agent'], contains('Mozilla/5.0'));
    expect(
      kesongImageHeaders('https://p2.music.126.net/avatar.jpg'),
      isNotNull,
    );
    expect(
      kesongImageHeaders('https://y.gtimg.cn/music/photo/1.jpg'),
      isNull,
      reason: 'QQ 音乐图床不需要额外 UA，保持原样',
    );
    expect(
      kesongImageHeaders('https://p1.music.126.net.evil.example/1.jpg'),
      isNull,
    );
    expect(kesongImageHeaders('not a url'), isNull);
    expect(kesongImageHeaders(''), isNull);
  });
}
