import '../models/quality_preference.dart';
import '../models/track.dart';

/// 社区解析器：官方接口拿不到（会员曲/下架）或只给试听时，向第三方接口再要一次地址。
abstract interface class CommunityResolver {
  String get id;

  /// 界面上给用户看的名字。
  String get name;

  Set<MusicSource> get supports;

  Future<PlayUrl> resolve(Track track);
}

/// 可选能力：社区解析器按用户音质偏好选档位，拿不到就逐级降。
abstract interface class QualityAwareResolver {
  Future<PlayUrl> resolveWithQuality(
    Track track,
    AudioQualityPreference preference,
  );
}

/// 可选能力：声明「我能处理哪些来源」的解析器，插件纯音源用；
abstract interface class OpenCommunityResolver {
  bool accepts(MusicSource source);
}

/// 可选能力：声明自己最高只能提供到第几档音质（standard=1 / high=2 / lossless=3）。
abstract interface class QualityCappedResolver {
  int? get maxQualityRank;
}

/// 可选能力：解析器优先级（1 优先 / 0 普通 / -1 后置）。
abstract interface class PrioritizedResolver {
  int get priority;
}

/// 可选能力：宿主结束本轮取流竞速后，取消仍在等待的解析调用，避免慢脚本占住运行时影响下一首。
abstract interface class CancellableResolver {
  void cancelPending();
}

/// 可选能力：解析结果的音质随第三方线路波动，声明的最高档位只是上限、不能当作实际码率兜底。
abstract interface class DynamicQualityResolver {
  bool get qualityIsDynamic;
}

/// 可选能力：解析器底层单一依赖的上游正处于风控冷却期。
abstract interface class UpstreamCooldownAwareResolver {
  bool get isUpstreamCoolingDown;
}

/// 跨平台线路提供者标记：只有插件/LX 解析器实现它。
abstract interface class CrossPlatformLineResolver {}

/// 可选能力（模式 B）：插件/LX 内部自带跨平台搜索。
abstract interface class CrossPlatformSelfResolver {
  bool get supportsSelfCrossSearch;

  Future<PlayUrl> resolveWithCrossCandidates(
    Track origin,
    List<Track> publicCandidates,
  );
}
