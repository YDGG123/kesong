import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/features/library/models/cache_models.dart';
import 'package:kesong/features/player/data/aggregate_search.dart';
import 'package:kesong/features/player/data/source_models.dart';
import 'package:kesong/features/player/models/track.dart';

/// 旧版（插件化之前）写出的酷狗曲目 JSON：6 个酷狗私有字段在顶层。
Map<String, dynamic> _legacyKugouJson({
  String id = 'kugou:hashMain',
  String ref = 'hashMain',
  String title = '稻香',
  String artist = '周杰伦',
}) {
  return <String, dynamic>{
    'id': id,
    'source': 'kugou',
    'title': title,
    'artist': artist,
    'album': '魔杰座',
    'cover': 'https://img.example/cover.jpg',
    'duration': 223.0,
    'quality': 'flac',
    'vip': true,
    'ref': ref,
    'cloudAudioId': 1001,
    'cloudFileid': 'file-9',
    'kugouAuthTicket': <String, dynamic>{
      'auth': 'ticket-token',
      'openTime': 1700000000000,
      'moduleId': 51,
    },
    'kugouHqHash': 'hq-hash',
    'kugouSqHash': 'sq-hash',
    'addedAt': 1710000000,
    'alts': <dynamic>[
      <String, dynamic>{
        'id': 'qq:mid-alt',
        'source': 'qq',
        'title': '稻香',
        'artist': '周杰伦',
        'album': '魔杰座',
        'cover': null,
        'duration': 223.0,
        'quality': '320k',
        'vip': false,
        'ref': 'mid-alt',
      },
    ],
  };
}

void _expectLegacyFields(Track track) {
  expect(track.id, 'kugou:hashMain');
  expect(track.source, MusicSource.kugou);
  expect(track.title, '稻香');
  expect(track.artist, '周杰伦');
  expect(track.album, '魔杰座');
  expect(track.cover, 'https://img.example/cover.jpg');
  expect(track.duration, 223.0);
  expect(track.quality, 'flac');
  expect(track.vip, isTrue);
  expect(track.ref, 'hashMain');
  expect(track.cloudAudioId, 1001);
  expect(track.cloudFileid, 'file-9');
  expect(track.kugouAuthTicket?.auth, 'ticket-token');
  expect(track.kugouAuthTicket?.openTime, 1700000000000);
  expect(track.kugouAuthTicket?.moduleId, 51);
  expect(track.kugouHqHash, 'hq-hash');
  expect(track.kugouSqHash, 'sq-hash');
  expect(track.addedAt, 1710000000);
  expect(track.alts, hasLength(1));
  expect(track.alts.single.id, 'qq:mid-alt');
  expect(track.alts.single.source, MusicSource.qq);
}

void main() {
  group('Track.data 迁移与旧数据兼容', () {
    test('旧扁平 JSON 读入：6 个酷狗字段进 data，兼容 getter 全部可读', () {
      final raw = jsonDecode(jsonEncode(_legacyKugouJson()));
      final track = Track.fromJson(raw)!;
      _expectLegacyFields(track);
      for (final key in Track.legacyDataKeys) {
        expect(track.data.containsKey(key), isTrue, reason: '缺 $key');
      }
      // 兼容 getter 读的就是 data，不另存副本。
      expect(track.data['cloudAudioId'], 1001);
      expect(track.data['cloudFileid'], 'file-9');
      expect(track.data['kugouHqHash'], 'hq-hash');
      expect(track.data['kugouSqHash'], 'sq-hash');
      expect(track.data['addedAt'], 1710000000);
      expect(track.data['kugouAuthTicket'], isA<Map>());
    });

    test('旧数据 → toJson 同时写 data 与旧扁平字段，再读回来完全一致', () {
      final first = Track.fromJson(jsonDecode(jsonEncode(_legacyKugouJson())))!;
      final encoded = first.toJson();
      expect(encoded['data'], isA<Map>());
      expect(encoded['cloudAudioId'], 1001);
      expect(encoded['cloudFileid'], 'file-9');
      expect(encoded['kugouHqHash'], 'hq-hash');
      expect(encoded['kugouSqHash'], 'sq-hash');
      expect(encoded['addedAt'], 1710000000);
      expect((encoded['kugouAuthTicket'] as Map)['auth'], 'ticket-token');
      expect(encoded['alts'], isA<List>());

      final second = Track.fromJson(jsonDecode(jsonEncode(encoded)))!;
      _expectLegacyFields(second);
      expect(second.data, equals(first.data));
      expect(jsonEncode(second.toJson()), jsonEncode(encoded));
    });

    test('旧版读取方只认扁平字段：双写内容可被旧逻辑还原', () {
      final track = Track(
        id: 'kugou:h2',
        source: MusicSource.kugou,
        title: '晴天',
        artist: '周杰伦',
        ref: 'h2',
        cloudAudioId: 42,
        kugouHqHash: 'hq2',
        addedAt: 99,
        data: const <String, dynamic>{'extraKugouField': '保留'},
      );
      final json = track.toJson();
      expect(json['cloudAudioId'], 42);
      expect(json['kugouHqHash'], 'hq2');
      expect(json['addedAt'], 99);
      expect((json['data'] as Map)['extraKugouField'], '保留');

      // 模拟旧版只读顶层字段：忽略 data 后仍能拿到 6 字段。
      final legacyView = Map<String, dynamic>.of(json)..remove('data');
      final readByOldReader = Track.fromJson(legacyView)!;
      expect(readByOldReader.cloudAudioId, 42);
      expect(readByOldReader.kugouHqHash, 'hq2');
      expect(readByOldReader.addedAt, 99);
    });

    test('无 data 非酷狗曲目：不写 data 也不写旧扁平字段', () {
      final track = Track(
        id: 'qq:mid1',
        source: MusicSource.qq,
        title: '稻香',
        artist: '周杰伦',
        ref: 'mid1',
      );
      final json = track.toJson();
      expect(json.containsKey('data'), isFalse);
      expect(json.containsKey('cloudAudioId'), isFalse);
      expect(json.containsKey('kugouHqHash'), isFalse);
      final back = Track.fromJson(json)!;
      expect(back.data, isEmpty);
      expect(back.cloudAudioId, isNull);
      expect(back.kugouAuthTicket, isNull);
      expect(back.addedAt, isNull);
      expect(back.source, MusicSource.qq);
    });

    test('插件源 Track：任意 data 原样往返（嵌套结构/中文/列表）', () {
      final pluginData = <String, dynamic>{
        'songId': '90001',
        'quality': <String, dynamic>{'flac': true, 'hash': 'abc'},
        'tags': <String>['华语', '流行'],
        'note': '中文备注',
        'score': 9.5,
      };
      final track = Track(
        id: 'my-source:90001',
        source: const MusicSource('my-source', '我的源'),
        title: '晴天',
        artist: '周杰伦',
        ref: '90001',
        duration: 269,
        quality: 'flac',
        data: pluginData,
      );
      final json = jsonDecode(jsonEncode(track.toJson())) as Map;
      expect(json['source'], 'my-source');
      expect(json.containsKey('cloudAudioId'), isFalse);
      expect(json['data'], isA<Map>());

      final back = Track.fromJson(json)!;
      expect(back.source.id, 'my-source');
      expect(back.source.label, 'my-source');
      expect(back.data['songId'], '90001');
      expect(back.data['quality'], <String, dynamic>{
        'flac': true,
        'hash': 'abc',
      });
      expect(back.data['tags'], <String>['华语', '流行']);
      expect(back.data['note'], '中文备注');
      expect(back.data['score'], 9.5);
    });

    test('data 不可变：外部改传入的 map 不影响 Track，也不可为空值', () {
      final input = <String, dynamic>{'a': 1, 'nil': null};
      final track = Track(
        id: 'kugou:x',
        source: MusicSource.kugou,
        title: 't',
        artist: 'a',
        ref: 'x',
        data: input,
      );
      input['a'] = 999;
      input['b'] = 2;
      expect(track.data['a'], 1);
      expect(track.data.containsKey('b'), isFalse);
      expect(track.data.containsKey('nil'), isFalse);
      expect(() => track.data['c'] = 3, throwsUnsupportedError);
    });

    test('data 与旧命名参数同时给出时，data 里的值优先', () {
      final track = Track(
        id: 'kugou:x',
        source: MusicSource.kugou,
        title: 't',
        artist: 'a',
        ref: 'x',
        data: const <String, dynamic>{'cloudAudioId': 7},
        cloudAudioId: 99,
      );
      expect(track.cloudAudioId, 7);
    });

    test('copyWith 保留 data，并能只改 data 或只改旧字段', () {
      final base = Track.fromJson(_legacyKugouJson())!;
      final renamed = base.copyWith(title: '七里香');
      expect(renamed.title, '七里香');
      expect(renamed.cloudAudioId, 1001);
      expect(renamed.kugouAuthTicket?.auth, 'ticket-token');
      expect(renamed.alts, hasLength(1));

      final patched = base.copyWith(cloudAudioId: 2002);
      expect(patched.cloudAudioId, 2002);
      expect(patched.kugouHqHash, 'hq-hash');

      final replaced = base.copyWith(
        data: const <String, dynamic>{'cloudAudioId': 55, 'newKey': 'v'},
      );
      expect(replaced.cloudAudioId, 55);
      // data 显式替换后不再有旧的 hq/sq/ticket 字段
      expect(replaced.kugouHqHash, isNull);
      expect(replaced.kugouSqHash, isNull);
      expect(replaced.kugouAuthTicket, isNull);
      expect(replaced.data['newKey'], 'v');
    });

    test('非法 JSON 仍返回 null', () {
      expect(Track.fromJson(null), isNull);
      expect(Track.fromJson(<String, dynamic>{'id': 'x'}), isNull);
      expect(
        Track.fromJson(<String, dynamic>{
          'id': 'x',
          'ref': 'r',
          'title': 't',
          'data': 'not-a-map',
        })?.data,
        isEmpty,
      );
    });
  });

  group('存储键旧样例兼容（§9 表中有 Track JSON 的键）', () {
    final legacyTrack = _legacyKugouJson();
    final altTrack = <String, dynamic>{
      'id': 'qq:mid1',
      'source': 'qq',
      'title': '稻香',
      'artist': '周杰伦',
      'ref': 'mid1',
      'duration': 223.0,
      'quality': '320k',
      'vip': false,
    };

    test('kesong.library.v1：recents 列表', () {
      final raw = jsonEncode(<String, dynamic>{
        'recents': <dynamic>[legacyTrack, altTrack],
      });
      final decoded = jsonDecode(raw) as Map;
      final tracks = (decoded['recents'] as List)
          .map(Track.fromJson)
          .whereType<Track>()
          .toList();
      expect(tracks, hasLength(2));
      _expectLegacyFields(tracks.first);
      expect(tracks.last.source, MusicSource.qq);

      final rewritten = jsonEncode(<String, dynamic>{
        'recents': tracks.map((t) => t.toJson()).toList(),
      });
      final again = (jsonDecode(rewritten)['recents'] as List)
          .map(Track.fromJson)
          .whereType<Track>()
          .toList();
      expect(again.first.cloudAudioId, 1001);
      expect(again.first.kugouSqHash, 'sq-hash');
      expect(again.last.id, 'qq:mid1');
    });

    test('kesong.cloud.liked.v1：tracks 列表', () {
      final raw = jsonEncode(<String, dynamic>{
        'userid': 'u1',
        'at': 1710000000000,
        'tracks': <dynamic>[legacyTrack],
      });
      final decoded = jsonDecode(raw) as Map;
      final tracks = (decoded['tracks'] as List)
          .map(Track.fromJson)
          .whereType<Track>()
          .toList();
      _expectLegacyFields(tracks.single);
      final back = Track.fromJson(
        jsonDecode(jsonEncode(tracks.single.toJson())),
      )!;
      expect(back.addedAt, 1710000000);
      expect(back.cloudFileid, 'file-9');
    });

    test('kesong.cloud.lists.v1：歌单元信息数组（不含 Track，但同包不丢字段）', () {
      final raw = jsonEncode(<String, dynamic>{
        'userid': 'u1',
        'at': 1710000000000,
        'list': <dynamic>[
          <String, dynamic>{
            'listid': '1',
            'gid': 'g1',
            'name': '我喜欢的音乐',
            'count': 12,
            'cover': 'https://img.example/l.jpg',
            'isOwn': true,
            'isLike': true,
          },
        ],
      });
      final decoded = jsonDecode(raw) as Map;
      final rows = decoded['list'] as List;
      expect(rows.single['listid'], '1');
      expect(rows.single['name'], '我喜欢的音乐');
    });

    test('kesong.fm.daily.v1：tracks + date', () {
      final raw = jsonEncode(<String, dynamic>{
        'date': '2026-12-20',
        'tracks': <dynamic>[legacyTrack],
      });
      final decoded = jsonDecode(raw) as Map;
      expect(decoded['date'], '2026-12-20');
      final track = Track.fromJson((decoded['tracks'] as List).single)!;
      _expectLegacyFields(track);
      expect(track.kugouAuthTicket?.moduleId, 51);
    });

    test('kesong.cache.v1：entries 映射里的 CacheEntry.track', () {
      final raw = jsonEncode(<String, dynamic>{
        'entries': <String, dynamic>{
          'kugou:hashMain': <String, dynamic>{
            'id': 'kugou:hashMain',
            'track': legacyTrack,
            'file': '/cache/hashMain.flac',
            'size': 30000000,
            'addedAt': 1710000000,
            'atime': 1710000100,
            'via': 'kugou',
            'kbps': 999,
            'bitrate': 999000,
            'rv': 2,
          },
        },
      });
      final decoded = jsonDecode(raw) as Map;
      final entries = decoded['entries'] as Map;
      final entry = CacheEntry.fromJson(entries['kugou:hashMain'])!;
      _expectLegacyFields(entry.track);
      expect(entry.viaSource, 'kugou');
      expect(entry.kbps, 999);
      final rewritten = CacheEntry.fromJson(
        jsonDecode(jsonEncode(entry.toJson())),
      )!;
      expect(rewritten.track.kugouSqHash, 'sq-hash');
      expect(rewritten.track.cloudAudioId, 1001);
    });

    test('kesong.player.session.v1：track + queue + 播放位置', () {
      final raw = jsonEncode(<String, dynamic>{
        'track': legacyTrack,
        'queue': <dynamic>[legacyTrack, altTrack],
        'index': 1,
        'position': 42.5,
        'rate': 1.0,
        'mode': 'repeatAll',
        'savedAt': 1710000200000,
      });
      final decoded = jsonDecode(raw) as Map;
      final track = Track.fromJson(decoded['track'])!;
      _expectLegacyFields(track);
      final queue = (decoded['queue'] as List)
          .map(Track.fromJson)
          .whereType<Track>()
          .toList();
      expect(queue, hasLength(2));
      expect(queue.first.kugouHqHash, 'hq-hash');
      expect(queue.last.id, 'qq:mid1');
      expect(decoded['index'], 1);
      expect(decoded['position'], 42.5);
    });
  });

  group('MusicSource 值对象', () {
    test('内置三源常量与 id 相等', () {
      expect(MusicSource.fromId('kugou'), MusicSource.kugou);
      expect(MusicSource.fromId('qq'), MusicSource.qq);
      expect(MusicSource.fromId('kuwo'), MusicSource.kuwo);
      expect(const MusicSource('qq').label, 'qq');
      expect(const MusicSource('qq', 'QQ 音乐'), MusicSource.qq);
      expect(MusicSource.qq.hashCode, const MusicSource('qq').hashCode);
    });

    test('未知 id 不回退酷狗，空 id 归为 unknown', () {
      final unknown = MusicSource.fromId('plugin-foo');
      expect(unknown.id, 'plugin-foo');
      expect(unknown == MusicSource.kugou, isFalse);
      expect(unknown == MusicSource.fromId('plugin-foo'), isTrue);
      expect(MusicSource.fromId('').id, 'unknown');
      expect(MusicSource.fromId(null).id, 'unknown');
    });
  });

  group('P0 扩展字段', () {
    test('SearchResult.hasMore 可空且默认 null', () {
      expect(const SearchResult(tracks: <Track>[], total: 0).hasMore, isNull);
      expect(
        const SearchResult(tracks: <Track>[], total: 0, hasMore: false).hasMore,
        isFalse,
      );
    });

    test('LyricFetch：旧 isKrc 参数语义保留，format 也能表明 krc', () {
      expect(const LyricFetch(raw: 'a', isKrc: true).isKrc, isTrue);
      expect(const LyricFetch(raw: 'a', isKrc: false).isKrc, isFalse);
      expect(const LyricFetch(raw: 'a', format: 'krc').isKrc, isTrue);
      expect(const LyricFetch(raw: 'a', format: 'lrc').isKrc, isFalse);
      expect(const LyricFetch(raw: 'a').format, isNull);
    });

    test('AggregateSearchResult.hasMore 优先用源显式值', () {
      AggregateSearchResult build({
        bool? explicit,
        int count = 0,
        int total = 0,
      }) {
        return AggregateSearchResult(
          items: const <Track>[],
          total: 0,
          rawCount: 0,
          states: <SourceSearchState>[
            SourceSearchState(
              source: MusicSource.kugou,
              ok: true,
              count: count,
              total: total,
              elapsedMs: 1,
              hasMore: explicit,
            ),
          ],
          elapsedMs: 1,
        );
      }

      // 显式 false：即使条数凑满一页也不再判定有下一页。
      expect(
        build(
          explicit: false,
          count: 20,
          total: 999,
        ).hasMore(page: 1, pageSize: 20),
        isFalse,
      );
      // 显式 true：即使条数很少也允许继续加载。
      expect(
        build(
          explicit: true,
          count: 2,
          total: 2,
        ).hasMore(page: 1, pageSize: 20),
        isTrue,
      );
      // 未显式给出：沿用旧判定。
      expect(
        build(count: 20, total: 999).hasMore(page: 1, pageSize: 20),
        isTrue,
      );
      expect(build(count: 2, total: 2).hasMore(page: 1, pageSize: 20), isFalse);
    });
  });
}
