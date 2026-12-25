/// 自动缓存上限的默认值与可选档位。
const int _cacheGib = 1024 * 1024 * 1024;
const int kDefaultCacheLimitBytes = 2 * _cacheGib;
const List<int> kCacheLimitOptionsBytes = <int>[
  1 * _cacheGib,
  2 * _cacheGib,
  4 * _cacheGib,
  8 * _cacheGib,
  16 * _cacheGib,
  32 * _cacheGib,
];

/// 只接受预设档位；旧设置缺失或脏数据都回到默认 2GB。
int normalizeCacheLimitBytes(Object? raw) {
  if (raw is int && kCacheLimitOptionsBytes.contains(raw)) return raw;
  return kDefaultCacheLimitBytes;
}
