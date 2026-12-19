import 'dart:async';
import 'dart:convert';

import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

import '../models/quality_preference.dart';
import '../models/track.dart';
import 'device_identity.dart';
import 'kugou_play_auth.dart';
import 'moe_http.dart';
import 'playback_auth.dart';
import 'prefs.dart';
import 'source_models.dart';

export 'source_models.dart';

class LyricCandidate {
  const LyricCandidate({
    required this.id,
    required this.accessKey,
    required this.song,
    required this.singer,
    this.durationMs = 0,
    this.score = 0,
    this.krcType = 0,
    this.productFrom = '',
  });

  final String id;
  final String accessKey;
  final String song;
  final String singer;
  final int durationMs;
  final num score;
  final int krcType;
  final String productFrom;

  double get weightForTest =>
      rankLyricCandidates(<LyricCandidate>[this], 0).first._weight(0);
}

extension _RankWeight on LyricCandidate {
  double _weight(double durationSec) {
    var value = score.toDouble();
    if (productFrom == '官方推荐歌词') value += 1000;
    if (krcType == 1) value += 100;
    final durMs = durationSec > 0 ? durationSec * 1000 : 0;
    if (durMs > 0 && durationMs > 0) {
      final gap = (durationMs - durMs).abs();
      if (gap <= 1200) {
        value += 80;
      } else if (gap >= 6000) {
        value -= 500;
      }
    }
    return value;
  }
}

/// 候选排序：官方推荐优先，其次完整版（krctype=1），再看时长吻合与分数。
List<LyricCandidate> rankLyricCandidates(
  List<LyricCandidate> list,
  double durationSec,
) {
  final ranked = List<LyricCandidate>.of(list);
  ranked.sort(
    (a, b) => b._weight(durationSec).compareTo(a._weight(durationSec)),
  );
  return ranked;
}

/// KRC 前 4 字节是 `krc1`，之后每字节与固定密钥异或得到 zlib 流。
const List<int> krcMagic = <int>[0x6b, 0x72, 0x63, 0x31];
const List<int> krcXorKey = <int>[
  0x40,
  0x47,
  0x61,
  0x77,
  0x5e,
  0x32,
  0x74,
  0x47,
  0x51,
  0x36,
  0x31,
  0x2d,
  0xce,
  0xd2,
  0x6e,
  0x69,
];

/// 把酷狗返回的 base64 KRC 解成明文。不是 KRC / 没有逐字数据时抛 [SourceException]。
String decodeKrcBase64(String base64Text) {
  List<int> raw;
  try {
    raw = base64Decode(base64Text.replaceAll(RegExp(r'\s+'), ''));
  } on FormatException {
    throw const SourceException('KRC 不是有效的 base64');
  }
  if (raw.length < 8) throw const SourceException('KRC 太短');
  for (var i = 0; i < 4; i++) {
    if (raw[i] != krcMagic[i]) throw const SourceException('不是 KRC 格式');
  }
  final zip = List<int>.generate(raw.length - 4, (i) {
    return raw[i + 4] ^ krcXorKey[i % krcXorKey.length];
  });
  String text;
  try {
    final inflated = ZLibDecoder().convert(zip);
    text = utf8.decode(inflated).replaceFirst('\uFEFF', '');
  } catch (_) {
    throw const SourceException('KRC 解压失败');
  }
  if (!RegExp(r'(?:^|\n)\[\d+,\d+\]<').hasMatch(text)) {
    throw const SourceException('KRC 里没有逐字数据');
  }
  return text;
}

class _TrackerProfile {
  const _TrackerProfile({
    required this.appid,
    required this.clientver,
    required this.version,
    required this.pid,
    required this.page,
    required this.ppage,
    required this.keySalt,
    required this.signSalt,
  });

  final String appid;
  final String clientver;
  final String version;
  final String pid;
  final String page;
  final String ppage;
  final String keySalt;
  final String signSalt;
}

/// 酷狗取流接口的 quality 取值，按偏好从高到低排列。
List<String> kugouQualityLadder(AudioQualityPreference preference) {
  return switch (preference) {
    AudioQualityPreference.lossless => const <String>['flac', '320', '128'],
    AudioQualityPreference.high => const <String>['320', '128'],
    AudioQualityPreference.standard => const <String>['128'],
  };
}

int _qualityTokenRank(String token) {
  return switch (token) {
    'flac' || 'high' || 'super' => 3,
    '320' => 2,
    _ => 1,
  };
}

int _playUrlRank(PlayUrl url) {
  final clean = url.format.toLowerCase().trim();
  if (clean == 'flac' || clean == 'ape' || clean == 'wav') return 3;
  final byBitrate = qualityRankForBitrate(url.bitrate);
  if (byBitrate > 0) return byBitrate;
  if (clean == 'mp3' || clean == 'm4a' || clean == 'aac') return 1;
  return 0;
}

bool _meetsQuality(PlayUrl url, AudioQualityPreference preference) {
  return _playUrlRank(url) >= preference.expectedRank;
}

String _hashForQuality(Track track, String quality) {
  if (quality == 'flac') {
    final sq = track.kugouSqHash;
    if (sq != null && sq.isNotEmpty) return sq.toLowerCase();
  }
  if (quality == '320') {
    final hq = track.kugouHqHash;
    if (hq != null && hq.isNotEmpty) return hq.toLowerCase();
  }
  return track.ref.toLowerCase();
}

/// iOS 的 AVPlayer 不支持 Ogg Vorbis，取流时明确拒绝 .ogg/.opus 地址。
bool _isUnsupportedOgg(Object? ext, String url) {
  final clean = '${ext ?? ''}'.toLowerCase().trim();
  if (clean == 'ogg' || clean == 'opus') return true;
  final path = Uri.tryParse(url)?.path.toLowerCase() ?? url.toLowerCase();
  return path.endsWith('.ogg') || path.endsWith('.opus');
}

class KugouClient implements MusicSourceClient, QualityAwareSourceClient {
  KugouClient({
    MoeHttpClient? http,
    KeyValueStore? store,
    this.random,
    this.authSource,
  }) : _http = http ?? MoeHttpClient(),
       _store = store ?? MemoryKeyValueStore() {
    _playAuth = KugouPlayAuth(http: _http, store: _store);
  }

  final MoeHttpClient _http;
  final KeyValueStore _store;
  final Random? random;
  final PlaybackAuthSource? authSource;
  late final KugouPlayAuth _playAuth;

  @override
  MusicSource get source => MusicSource.kugou;

  static const String salt = 'LnT6xpN3khm36zse0QzvmgTZ3waWdRSA';
  static const int appId = 3116;
  static const String appUa =
      'Android15-1070-11083-46-0-DiscoveryDRADProtocol-wifi';

  DeviceIdentity? _device;
  List<String> _resolveTrace = <String>[];
  bool _accountDead = false;

  /// 最近一次取流的步骤记录，失败时给诊断面板/错误提示用。
  @override
  List<String> get resolveTrace => List<String>.unmodifiable(_resolveTrace);

  Future<DeviceIdentity> _identity({bool reload = false}) async {
    if (!reload && _device != null) return _device!;
    return _device = await loadOrCreateDeviceIdentity(_store, random: random);
  }

  /// signature = md5(盐 + 参数按 key 升序拼成 k=v + 盐)
  static String sign(Map<String, Object> params) {
    final keys = params.keys.toList()..sort();
    final body = keys.map((key) => '$key=${params[key]}').join();
    return md5.convert(utf8.encode('$salt$body$salt')).toString();
  }

  static String md5Hex(String text) =>
      md5.convert(utf8.encode(text)).toString();

  static String _query(Map<String, Object?> params) {
    return params.entries
        .map(
          (entry) =>
              '${Uri.encodeQueryComponent(entry.key)}='
              '${Uri.encodeQueryComponent('${entry.value}')}',
        )
        .join('&');
  }

  static String? _httpsImage(String? url) {
    if (url == null || url.isEmpty) return null;
    return url
        .replaceFirst(RegExp(r'^http://'), 'https://')
        .replaceAll('{size}', '480');
  }

  @override
  Future<SearchResult> search(
    String keyword, {
    int page = 1,
    int pageSize = 20,
  }) async {
    final dev = await _identity();
    final params = <String, Object>{
      'keyword': keyword,
      'page': page,
      'pagesize': pageSize,
      'platform': 'AndroidFilter',
      'iscorrection': 1,
      'privilegefilter': 0,
      'area_code': 1,
      'dopicfull': 1,
      'clientver': 201,
      'dfid': dev.dfid,
      'mid': dev.mid,
      'uuid': '-',
      'appid': appId,
      'clienttime': DateTime.now().millisecondsSinceEpoch ~/ 1000,
    };
    params['signature'] = sign(params);
    final uri = Uri.parse(
      'https://complexsearch.kugou.com/v2/search/song?${_query(params)}',
    );
    final body = await _http.getJson(
      uri,
      headers: const <String, String>{'User-Agent': appUa},
    );
    if (body is! Map) throw const SourceException('酷狗搜索返回格式异常');
    final status = body['status'];
    final data = body['data'];
    if (status != 1 || data is! Map) {
      final code = body['error_code'] ?? '未知错误';
      throw SourceException('酷狗搜索失败（$code）');
    }
    final lists = data['lists'];
    final tracks = <Track>[];
    if (lists is List) {
      for (final item in lists) {
        final track = _trackFromSearchItem(item);
        if (track != null) tracks.add(track);
      }
    }
    final totalRaw = data['total'];
    final total = totalRaw is num ? totalRaw.toInt() : tracks.length;
    return SearchResult(tracks: tracks, total: total);
  }

  Track? _trackFromSearchItem(Object? raw) {
    if (raw is! Map) return null;
    final hash = raw['FileHash'];
    if (hash is! String || hash.isEmpty) return null;
    // 搜索接口里真正的 album_audio_id 是 MixSongID（ID 同值）；Audioid 是。
    final albumAudio = _firstPositiveInt(<Object?>[
      raw['MixSongID'],
      raw['MixSongId'],
      raw['mixsongid'],
      raw['ID'],
      raw['AlbumAudioID'],
      raw['Audioid'],
    ]);
    final durationRaw = raw['Duration'];
    final duration = durationRaw is num ? durationRaw.toDouble() : null;
    final payType = raw['PayType'];
    return Track(
      id: 'kugou:$hash',
      source: MusicSource.kugou,
      title: (raw['SongName'] as String?)?.trim().isNotEmpty == true
          ? (raw['SongName'] as String)
          : ((raw['FileName'] as String?) ?? '未知曲目'),
      artist: (raw['SingerName'] as String?)?.trim().isNotEmpty == true
          ? (raw['SingerName'] as String)
          : '未知歌手',
      album: raw['AlbumName'] as String?,
      cover: _httpsImage(raw['Image'] as String?),
      duration: duration,
      ref: hash,
      quality:
          raw['SQFileHash'] is String &&
              (raw['SQFileHash'] as String).isNotEmpty
          ? 'flac'
          : raw['HQFileHash'] is String &&
                (raw['HQFileHash'] as String).isNotEmpty
          ? '320k'
          : '128k',
      vip: payType == 3,
      cloudAudioId: albumAudio,
      kugouHqHash: _validHash(raw['HQFileHash']),
      kugouSqHash: _validHash(raw['SQFileHash']),
    );
  }

  static int? _firstPositiveInt(List<Object?> values) {
    for (final raw in values) {
      if (raw is num && raw > 0) return raw.toInt();
      if (raw is String) {
        final parsed = int.tryParse(raw.trim());
        if (parsed != null && parsed > 0) return parsed;
      }
    }
    return null;
  }

  static String? _validHash(Object? raw) {
    if (raw is! String) return null;
    final value = raw.trim();
    if (value.length < 16 || value.replaceAll('0', '').isEmpty) return null;
    return value.toLowerCase();
  }

  /// 取播放地址：。
  @override
  Future<PlayUrl> resolve(Track track) {
    return resolveWithQuality(track, AudioQualityPreference.standard);
  }

  /// 按用户音质偏好取流：无损优先时授权/V5 接口按 flac → 320 → 128 逐档尝试。
  @override
  Future<PlayUrl> resolveWithQuality(
    Track track,
    AudioQualityPreference preference,
  ) async {
    _resolveTrace = <String>[];
    _accountDead = false;
    final auth = authSource;
    var credentials = auth?.current;
    if (credentials != null && !credentials.isLoggedIn) credentials = null;
    // 私人 FM 会员曲的高品/无损授权要按正式 album_audio_id（MixSongID）走：。
    final effectiveTrack =
        credentials != null && preference != AudioQualityPreference.standard
        ? await _withCatalogAudioId(track)
        : track;
    final hash = effectiveTrack.ref.toLowerCase();
    var refreshed = false;

    while (true) {
      if (credentials != null) {
        final hit = await _tryWithCredentials(
          effectiveTrack,
          hash,
          credentials,
          preference,
        );
        if (hit != null) return hit;
      } else {
        try {
          final dev = await _identity();
          final hit = await _resolveByTracker(effectiveTrack, dev, hash);
          if (hit != null) return hit;
        } catch (error) {
          _resolveTrace.add('trackercdn v2: $error');
        }
      }

      if (credentials != null && _accountDead && !refreshed && auth != null) {
        refreshed = true;
        try {
          final next = await auth.refresh(
            credentials.token,
            credentials.userid,
          );
          if (next != null && next.isLoggedIn) {
            await auth.clearAuthCache();
            _device = null;
            _accountDead = false;
            credentials = next;
            _resolveTrace.add('登录已续期，重试取流');
            continue;
          }
        } catch (error) {
          _resolveTrace.add('登录续期失败: $error');
        }
      }
      break;
    }

    // 对齐后的版本整条链路都没取到地址：可能曲库匹配的不是同一个版本。
    if (!identical(effectiveTrack, track) && credentials != null) {
      final fallback = await _tryWithCredentials(
        track,
        hash,
        credentials,
        preference,
      );
      if (fallback != null) return fallback;
    }

    try {
      final hit = await _resolveBySongInfo(effectiveTrack, hash);
      if (hit != null) return hit;
    } catch (error) {
      _resolveTrace.add('getSongInfo: $error');
    }

    final reason = _resolveTrace.join('；');
    final hint = track.vip
        ? (credentials == null ? '这首歌要会员，登录酷狗账号后可以播放' : '这首歌要会员，账号里没拿到可用地址')
        : '拿不到播放地址';
    throw SourceException(reason.isEmpty ? hint : '$hint（$reason）');
  }

  // v1 里存过搜索接口 Audioid（Scid）误当 album_audio_id 的错映射，直接弃用。
  static const String _fmCatalogKey = 'moe.fm.catalog.v2';
  static const int _fmCatalogTtlMs = 30 * 24 * 3600 * 1000;
  final Map<String, int> _fmCatalogAudioIds = <String, int>{};
  final Set<String> _fmCatalogMisses = <String>{};
  bool _fmCatalogLoaded = false;
  Future<void>? _fmCatalogLoad;

  Future<void> _ensureFmCatalogLoaded() async {
    if (_fmCatalogLoaded) return;
    _fmCatalogLoad ??= () async {
      try {
        final raw = await _store.getString(_fmCatalogKey);
        if (raw != null && raw.isNotEmpty) {
          final decoded = jsonDecode(raw);
          if (decoded is Map) {
            final now = DateTime.now().millisecondsSinceEpoch;
            decoded.forEach((key, value) {
              if (key is! String || value is! Map) return;
              final id = value['id'];
              final at = value['at'];
              if (id is num &&
                  id > 0 &&
                  (at is! num || now - at.toInt() < _fmCatalogTtlMs)) {
                _fmCatalogAudioIds[key] = id.toInt();
              }
            });
          }
        }
      } catch (_) {
        // 缓存坏了就当没有；回查会重新补齐。
      }
      _fmCatalogLoaded = true;
    }();
    await _fmCatalogLoad;
  }

  Future<void> _rememberFmCatalogId(String ref, int id) async {
    _fmCatalogAudioIds[ref] = id;
    _fmCatalogMisses.remove(ref);
    try {
      final now = DateTime.now().millisecondsSinceEpoch;
      await _store.setString(
        _fmCatalogKey,
        jsonEncode(<String, Object?>{
          for (final entry in _fmCatalogAudioIds.entries)
            entry.key: <String, int>{'id': entry.value, 'at': now},
        }),
      );
    } catch (_) {
      // 存不下不影响本次使用。
    }
  }

  /// 私人 FM 曲目补齐官方曲库的 album_audio_id。
  Future<Track> _withCatalogAudioId(Track track) async {
    if (track.kugouAuthTicket == null) return track;
    final hasHigh =
        (track.kugouHqHash?.isNotEmpty ?? false) ||
        (track.kugouSqHash?.isNotEmpty ?? false);
    if (!hasHigh) return track;
    final key = track.ref.toLowerCase();
    await _ensureFmCatalogLoaded();
    final cached = _fmCatalogAudioIds[key];
    if (cached != null && cached > 0) {
      _resolveTrace.add('FM 曲库匹配: 复用本地缓存');
      return track.copyWith(cloudAudioId: cached);
    }
    if (_fmCatalogMisses.contains(key)) return track;
    final keyword = '${track.title} ${track.artist}'.trim();
    if (keyword.isEmpty) return track;
    try {
      final result = await search(keyword, pageSize: 10);
      Track? match;
      for (final item in result.tracks) {
        final id = item.cloudAudioId;
        if (id == null || id == 0) continue;
        final sameRef = item.ref.toLowerCase() == key;
        final sameHq =
            track.kugouHqHash != null &&
            item.kugouHqHash?.toLowerCase() == track.kugouHqHash!.toLowerCase();
        final sameSq =
            track.kugouSqHash != null &&
            item.kugouSqHash?.toLowerCase() == track.kugouSqHash!.toLowerCase();
        if (sameRef || sameHq || sameSq) {
          match = item;
          break;
        }
      }
      if (match == null || match.cloudAudioId == null) {
        _fmCatalogMisses.add(key);
        _resolveTrace.add('FM 曲库匹配: 未找到同一版本');
        return track;
      }
      final id = match.cloudAudioId!;
      await _rememberFmCatalogId(key, id);
      _resolveTrace.add('FM 曲库匹配: 已对齐正式曲库 ID');
      return track.copyWith(
        cloudAudioId: id,
        kugouHqHash: track.kugouHqHash ?? match.kugouHqHash,
        kugouSqHash: track.kugouSqHash ?? match.kugouSqHash,
      );
    } catch (error) {
      _resolveTrace.add('FM 曲库匹配失败: $error');
      return track;
    }
  }

  Future<PlayUrl?> _tryWithCredentials(
    Track track,
    String hash,
    PlaybackCredentials credentials,
    AudioQualityPreference preference,
  ) async {
    // 首次登录后后台注册可能还没完成；这里先把正式 dfid 拿稳。
    var dev = await _identity(reload: true);
    if (preference != AudioQualityPreference.standard) {
      return _tryWithQuality(track, hash, credentials, preference, dev);
    }
    if (!track.vip) {
      try {
        final hit = await _resolveByTracker(
          track,
          dev,
          hash,
          credentials: credentials,
        );
        if (hit != null) return hit;
      } catch (error) {
        _resolveTrace.add('trackercdn v2+token: $error');
      }
    }

    try {
      final hit = await _resolveByAuthTicket(
        track,
        hash,
        credentials,
        preference,
      );
      if (hit != null) return hit;
    } catch (error) {
      _resolveTrace.add('授权取流: $error');
    }

    dev = await _identity();
    if (track.vip) {
      try {
        final hit = await _resolveByTracker(
          track,
          dev,
          hash,
          credentials: credentials,
        );
        if (hit != null) return hit;
      } catch (error) {
        _resolveTrace.add('trackercdn v2+token: $error');
      }
    }

    try {
      final hit = await _resolveByV5Url(
        track,
        dev,
        hash,
        credentials,
        preference,
      );
      if (hit != null) return hit;
    } catch (error) {
      _resolveTrace.add('v5/url+token: $error');
    }
    return null;
  }

  /// 高品/无损优先：先走有音质档位的账号授权链，再退 V5 与公开直链。
  Future<PlayUrl?> _tryWithQuality(
    Track track,
    String hash,
    PlaybackCredentials credentials,
    AudioQualityPreference preference,
    DeviceIdentity dev,
  ) async {
    PlayUrl? fallback;
    void keep(PlayUrl candidate) {
      final current = fallback;
      if (current == null || _playUrlRank(candidate) > _playUrlRank(current)) {
        fallback = candidate;
      }
    }

    try {
      final hit = await _resolveByAuthTicket(
        track,
        hash,
        credentials,
        preference,
      );
      if (hit != null) {
        if (_meetsQuality(hit, preference)) return hit;
        keep(hit);
      }
    } catch (error) {
      _resolveTrace.add('授权取流: $error');
    }

    if (!_accountDead) {
      try {
        final hit = await _resolveByV5Url(
          track,
          dev,
          hash,
          credentials,
          preference,
        );
        if (hit != null) {
          if (_meetsQuality(hit, preference)) return hit;
          keep(hit);
        }
      } catch (error) {
        _resolveTrace.add('v5/url+token: $error');
      }
    }

    final best = fallback;
    if (track.vip || best == null || _playUrlRank(best) < 1) {
      try {
        final hit = await _resolveByTracker(
          track,
          dev,
          hash,
          credentials: credentials,
        );
        if (hit != null) {
          if (_meetsQuality(hit, preference)) return hit;
          keep(hit);
        }
      } catch (error) {
        _resolveTrace.add('trackercdn v2+token: $error');
      }
    }
    return fallback;
  }

  void _markDeadIf(Object? body) {
    if (isKugouAuthDeadResponse(body)) _accountDead = true;
  }

  Future<PlayUrl?> _resolveByTracker(
    Track track,
    DeviceIdentity dev,
    String hash, {
    PlaybackCredentials? credentials,
  }) async {
    final tokenSuffix = credentials == null ? '' : '+token';
    final params = <String, Object?>{
      'cmd': '25',
      'pid': '3',
      'behavior': 'play',
      'hash': hash,
      'key': md5Hex('${hash}kgcloudv2'),
      'appid': '$appId',
      'mid': dev.mid,
      'clientver': '11440',
      'version': '8990',
      'album_audio_id': '${track.cloudAudioId ?? 0}',
      if (credentials != null) ...<String, Object?>{
        'userid': credentials.userid,
        'token': credentials.token,
        'vip': '1',
      },
    };
    final uri = Uri.parse(
      'https://trackercdn.kugou.com/i/v2/?${_query(params)}',
    );
    final body = await _http.getJson(
      uri,
      headers: const <String, String>{'User-Agent': appUa},
      timeout: const Duration(seconds: 10),
    );
    if (body is! Map) return null;
    _markDeadIf(body);
    final link =
        _firstUrl(body['url']) ??
        _firstUrl(body['backupUrl']) ??
        _firstUrl(body['backup_url']);
    if (link == null || link.isEmpty) {
      final error = body['error'] ?? body['status'] ?? '无直链';
      _resolveTrace.add('trackercdn v2$tokenSuffix: $error');
      return null;
    }
    if (_isUnsupportedOgg(body['extName'], link)) {
      _resolveTrace.add('trackercdn v2$tokenSuffix: 服务端返回了不兼容的 OGG 流');
      return null;
    }
    _resolveTrace.add('trackercdn v2$tokenSuffix: 成功');
    return PlayUrl(
      url: link,
      format: (body['extName'] as String?) ?? 'mp3',
      bitrate: body['bitRate'] is num ? (body['bitRate'] as num).toInt() : null,
      headers: const <String, String>{'User-Agent': appUa},
    );
  }

  /// 账号授权取流：概念版会员曲/私人 FM 的正式路径。
  Future<PlayUrl?> _resolveByAuthTicket(
    Track track,
    String hash,
    PlaybackCredentials credentials,
    AudioQualityPreference preference,
  ) async {
    final auth = authSource;
    if (auth == null) return null;
    try {
      await auth.ensureDeviceRegistered(credentials.token, credentials.userid);
      _device = null;
      _resolveTrace.add('设备注册: dfid 已登记');
    } catch (error) {
      _resolveTrace.add('设备注册: $error');
    }
    final dev = await _identity(reload: true);
    final preset = track.kugouAuthTicket;
    final ticketCache = <String, KugouSongTicket?>{};
    final ticketNotes = <String, String>{};

    Future<KugouSongTicket?> ticketFor(String targetHash) async {
      if (ticketCache.containsKey(targetHash)) return ticketCache[targetHash];
      if (preset != null && targetHash == hash) {
        final value = KugouSongTicket(
          auth: preset.auth,
          openTime: preset.openTime,
          moduleId: preset.moduleId,
        );
        ticketCache[targetHash] = value;
        return value;
      }
      // FM 票据只对应下发时那首标准哈希；高品/无损哈希改走账号授权。
      final outcome = await _playAuth.songTicket(
        credentials: credentials,
        device: dev,
        hash: targetHash,
        albumAudioId: track.cloudAudioId ?? 0,
        moduleId: 51,
      );
      if (outcome.dead) _accountDead = true;
      ticketNotes[targetHash] = outcome.note;
      ticketCache[targetHash] = outcome.value;
      return outcome.value;
    }

    final suffix = preset != null ? '（FM票据）' : '';
    const fmProfiles = <_TrackerProfile>[
      _TrackerProfile(
        appid: '3116',
        clientver: '11621',
        version: '11621',
        pid: '411',
        page: '967177915',
        ppage: '356753938,823673182,967485191',
        keySalt: '185672dd44712f60bb1736df5a377e82',
        signSalt: 'LnT6xpN3khm36zse0QzvmgTZ3waWdRSA',
      ),
    ];
    // 只走酷狗概念版身份（appid 3116）。
    const standardProfiles = <_TrackerProfile>[
      _TrackerProfile(
        appid: '3116',
        clientver: '11561',
        version: '11430',
        pid: '411',
        page: '967177915',
        ppage: '356753938,823673182,967485191',
        keySalt: '185672dd44712f60bb1736df5a377e82',
        signSalt: 'LnT6xpN3khm36zse0QzvmgTZ3waWdRSA',
      ),
    ];

    var lastNote = '无地址';
    PlayUrl? best;
    for (final quality in kugouQualityLadder(preference)) {
      if (best != null && _qualityTokenRank(quality) <= _playUrlRank(best)) {
        break;
      }
      final targetHash = _hashForQuality(track, quality);
      final songTicket = await ticketFor(targetHash);
      if (songTicket == null) {
        lastNote = ticketNotes[targetHash] ?? lastNote;
        if (ticketNotes[targetHash] != null) {
          _resolveTrace.add('歌曲授权: ${ticketNotes[targetHash]}');
          ticketNotes.remove(targetHash);
        }
        continue;
      }
      final note = ticketNotes.remove(targetHash);
      if (note != null) _resolveTrace.add('歌曲授权: $note');
      final profiles = songTicket.moduleId == 52
          ? fmProfiles
          : standardProfiles;

      for (final profile in profiles) {
        final clienttime = '${DateTime.now().millisecondsSinceEpoch ~/ 1000}';
        final params = <String, String>{
          'dfid': dev.dfid,
          'mid': dev.mid,
          'uuid': '-',
          'appid': profile.appid,
          'clientver': profile.clientver,
          'clienttime': clienttime,
          'token': credentials.token,
          'userid': credentials.userid,
          'album_id': '0',
          'album_audio_id': '${track.cloudAudioId ?? 0}',
          'area_code': '1',
          'behavior': 'play',
          'pid': profile.pid,
          'cmd': '26',
          'pidversion': '3001',
          'cdnBackup': '1',
          'module': '',
          'module_id': '${songTicket.moduleId}',
          'hash': targetHash,
          'auth': songTicket.auth,
          'open_time': '${songTicket.openTime}',
          'need_m': '0',
          'ptype': '0',
          'mtype': '0',
          'ssa_flag': 'is_fromtrack',
          'version': profile.version,
          'page_id': profile.page,
          'ppage_id': profile.ppage,
          'quality': quality,
        };
        params['key'] = md5Hex(
          '$targetHash${profile.keySalt}${profile.appid}${dev.mid}${credentials.userid}',
        );
        params['signature'] = _androidSign(params, profile.signSalt);
        try {
          final body = await _http.getJson(
            Uri.parse(
              'https://gateway.kugou.com/tracker/v5/url?${_query(params)}',
            ),
            headers: _authHeaders(dev, clienttime),
            timeout: const Duration(seconds: 12),
          );
          _markDeadIf(body);
          if (body is Map) {
            final link =
                _firstUrl(body['url']) ??
                _firstUrl(body['backupUrl']) ??
                _firstUrl(body['backup_url']);
            if (link != null && link.isNotEmpty) {
              if (_isUnsupportedOgg(body['extName'], link)) {
                lastNote = '服务端返回了不兼容的 OGG 流';
                continue;
              }
              final candidate = PlayUrl(
                url: link,
                format: (body['extName'] as String?) ?? 'mp3',
                bitrate: body['bitRate'] is num
                    ? (body['bitRate'] as num).toInt()
                    : null,
                headers: const <String, String>{'User-Agent': appUa},
              );
              if (_meetsQuality(candidate, preference)) {
                _resolveTrace.add('授权取流$suffix: 成功');
                return candidate;
              }
              // 请求了更高档位但服务端降级返回：记下当前最好结果。
              if (best == null ||
                  _playUrlRank(candidate) > _playUrlRank(best)) {
                best = candidate;
              }
              // 已拿到当前请求档位的最高可能结果（如无损档被降为 128 后。
              if (_playUrlRank(candidate) >= _qualityTokenRank(quality)) {
                break;
              }
              continue;
            }
            lastNote =
                '${body['error'] ?? body['errmsg'] ?? ''} '
                        '${body['errcode'] ?? ''}'
                    .trim();
            if (lastNote.isEmpty) lastNote = 'status=${body['status'] ?? '-'}';
          } else {
            lastNote = '返回格式异常';
          }
        } catch (error) {
          lastNote = '$error';
        }
      }
    }
    if (best != null) {
      _resolveTrace.add('授权取流$suffix: 成功');
      return best;
    }
    _resolveTrace.add('授权取流$suffix: $lastNote');
    return null;
  }

  /// 官方 App 播放会员曲用的 /v5/url，作为授权取流失败后的退路。
  Future<PlayUrl?> _resolveByV5Url(
    Track track,
    DeviceIdentity dev,
    String hash,
    PlaybackCredentials credentials,
    AudioQualityPreference preference,
  ) async {
    const appid = '3116';
    const clientver = '11430';
    const keySalt = '185672dd44712f60bb1736df5a377e82';
    const signSalt = 'LnT6xpN3khm36zse0QzvmgTZ3waWdRSA';
    PlayUrl? best;
    var lastNote = '无地址';
    for (final quality in kugouQualityLadder(preference)) {
      if (best != null && _qualityTokenRank(quality) <= _playUrlRank(best)) {
        break;
      }
      final targetHash = _hashForQuality(track, quality);
      final clienttime = '${DateTime.now().millisecondsSinceEpoch ~/ 1000}';
      final params = <String, String>{
        'album_id': '0',
        'album_audio_id': '${track.cloudAudioId ?? 0}',
        'appid': appid,
        'area_code': '1',
        'behavior': 'play',
        'cdnBackup': '1',
        'clienttime': clienttime,
        'clientver': clientver,
        'cmd': '26',
        'dfid': dev.dfid,
        'hash': targetHash,
        'IsFreePart': '0',
        'mid': dev.mid,
        'module': '',
        'page_id': '967177915',
        'pid': '411',
        'pidversion': '3001',
        'ppage_id': '356753938,823673182,967485191',
        'quality': quality,
        'ssa_flag': 'is_fromtrack',
        'token': credentials.token,
        'userid': credentials.userid,
        'uuid': '-',
        'version': '11430',
        'key': md5Hex(
          '$targetHash$keySalt$appid${dev.mid}${credentials.userid}',
        ),
      };
      params['signature'] = _androidSign(params, signSalt);
      final body = await _http.getJson(
        Uri.parse('https://gateway.kugou.com/v5/url?${_query(params)}'),
        headers: <String, String>{
          'User-Agent': appUa,
          'x-router': 'trackercdn.kugou.com',
          ..._authHeaders(dev, clienttime),
        },
        timeout: const Duration(seconds: 10),
      );
      if (body is! Map) continue;
      _markDeadIf(body);
      final link =
          _firstUrl(body['url']) ??
          _firstUrl(body['backupUrl']) ??
          _firstUrl(body['backup_url']);
      if (link == null || link.isEmpty) {
        final note =
            '${body['error'] ?? body['errmsg'] ?? ''} ${body['errcode'] ?? ''}'
                .trim();
        lastNote = note.isEmpty ? '无地址' : note;
        continue;
      }
      if (_isUnsupportedOgg(body['extName'], link)) {
        lastNote = '服务端返回了不兼容的 OGG 流';
        continue;
      }
      final candidate = PlayUrl(
        url: link,
        format: (body['extName'] as String?) ?? 'mp3',
        bitrate: body['bitRate'] is num
            ? (body['bitRate'] as num).toInt()
            : null,
        headers: const <String, String>{'User-Agent': appUa},
      );
      if (_meetsQuality(candidate, preference)) {
        _resolveTrace.add('v5/url+token: 成功');
        return candidate;
      }
      if (best == null || _playUrlRank(candidate) > _playUrlRank(best)) {
        best = candidate;
      }
    }
    if (best != null) {
      _resolveTrace.add('v5/url+token: 成功');
      return best;
    }
    _resolveTrace.add('v5/url+token: $lastNote');
    return null;
  }

  Map<String, String> _authHeaders(DeviceIdentity dev, String clienttime) {
    return <String, String>{
      'User-Agent': appUa,
      'dfid': dev.dfid,
      'mid': dev.mid,
      'clienttime': clienttime,
      'kg-rc': '1',
      'kg-thash': '5d816a0',
      'kg-rec': '1',
      'kg-rf': 'B9EDA08A64250DEFFBCADDEE00F8F25F',
    };
  }

  String _androidSign(Map<String, String> params, String salt) {
    final keys = params.keys.toList()..sort();
    final body = keys.map((key) => '$key=${params[key]}').join();
    return md5Hex('$salt$body$salt');
  }

  Future<PlayUrl?> _resolveBySongInfo(Track track, String hash) async {
    final uri = Uri.parse(
      'https://m.kugou.com/app/i/getSongInfo.php?cmd=playInfo'
      '&hash=${Uri.encodeQueryComponent(hash)}'
      '&_=${DateTime.now().millisecondsSinceEpoch}',
    );
    final body = await _http.getJson(
      uri,
      headers: const <String, String>{'User-Agent': appUa},
      timeout: const Duration(seconds: 10),
    );
    if (body is! Map) return null;
    final link = body['url'];
    if (link is! String || link.isEmpty) {
      final error = body['error'] ?? 'errcode=${body['errcode'] ?? '-'}';
      _resolveTrace.add('getSongInfo: $error');
      return null;
    }
    _resolveTrace.add('getSongInfo: 成功');
    return PlayUrl(
      url: link,
      format: (body['extName'] as String?) ?? 'mp3',
      bitrate: body['bitRate'] is num ? (body['bitRate'] as num).toInt() : null,
      headers: const <String, String>{'User-Agent': appUa},
    );
  }

  static String? _firstUrl(Object? raw) {
    if (raw is List && raw.isNotEmpty) {
      final first = raw.first;
      return first is String ? first : null;
    }
    if (raw is String) return raw;
    return null;
  }

  /// 歌词：搜候选 → 官方推荐优先 → 先 KRC，失败再退同一候选的 LRC。
  @override
  Future<LyricFetch?> lyric(Track track) async {
    final uri = Uri.parse(
      'https://krcs.kugou.com/search?ver=1&man=yes&client=mobi'
      '&keyword=&duration=&hash=${Uri.encodeQueryComponent(track.ref)}',
    );
    final body = await _http.getJson(
      uri,
      headers: const <String, String>{'User-Agent': appUa},
    );
    if (body is! Map) throw const SourceException('歌词搜索返回格式异常');
    final rawList = body['candidates'];
    final candidates = <LyricCandidate>[];
    if (rawList is List) {
      for (final item in rawList) {
        if (item is! Map) continue;
        final id = item['id'];
        final access = item['accesskey'];
        if (id == null || access == null) continue;
        final durationRaw = item['duration'];
        final durationMs = durationRaw is num
            ? durationRaw.toInt()
            : int.tryParse('$durationRaw') ?? 0;
        final krcRaw = item['krctype'];
        candidates.add(
          LyricCandidate(
            id: '$id',
            accessKey: '$access',
            song: '${item['song'] ?? ''}',
            singer: '${item['singer'] ?? ''}',
            durationMs: durationMs,
            score: item['score'] is num ? item['score'] as num : 0,
            krcType: krcRaw is num
                ? krcRaw.toInt()
                : int.tryParse('$krcRaw') ?? 0,
            productFrom: '${item['product_from'] ?? ''}',
          ),
        );
      }
    }
    if (candidates.isEmpty) return null;

    final ranked = rankLyricCandidates(candidates, track.duration ?? 0);
    var lastError = '歌词下载失败';
    for (final hit in ranked.take(4)) {
      try {
        final raw = await _download(hit, 'krc');
        return LyricFetch(raw: decodeKrcBase64(raw), isKrc: true);
      } on SourceException catch (error) {
        lastError = error.message;
      }
      try {
        final raw = await _download(hit, 'lrc');
        final text = _decodeLrcBase64(raw);
        return LyricFetch(raw: text, isKrc: false);
      } on SourceException catch (error) {
        lastError = error.message;
      }
    }
    throw SourceException(lastError);
  }

  Future<String> _download(LyricCandidate hit, String format) async {
    final uri = Uri.parse(
      'https://lyrics.kugou.com/download?ver=1&client=pc&fmt=$format'
      '&charset=utf8&id=${Uri.encodeQueryComponent(hit.id)}'
      '&accesskey=${Uri.encodeQueryComponent(hit.accessKey)}',
    );
    String text;
    try {
      text = await _http.getString(
        uri,
        headers: const <String, String>{'User-Agent': appUa},
      );
    } on MoeHttpException catch (error) {
      throw SourceException(error.message);
    }
    try {
      final body = jsonDecode(text);
      if (body is Map && body['content'] is String) {
        final content = body['content'] as String;
        if (content.isNotEmpty) return content;
      }
    } catch (_) {
      // 落到下面的统一错误。
    }
    throw SourceException('歌词下载无内容（$format）');
  }

  String _decodeLrcBase64(String base64Text) {
    String text;
    try {
      text = utf8
          .decode(base64Decode(base64Text.replaceAll(RegExp(r'\s+'), '')))
          .replaceFirst('\uFEFF', '');
    } catch (_) {
      throw const SourceException('LRC 解码失败');
    }
    if (!RegExp(r'\[\d{1,3}:\d{1,2}').hasMatch(text)) {
      throw const SourceException('LRC 里没有时间轴');
    }
    return text;
  }
}
