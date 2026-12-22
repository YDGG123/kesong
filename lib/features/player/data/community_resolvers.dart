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

/// 可选能力：声明「我能处理哪些来源」的解析器，插件纯音源用。
abstract interface class OpenCommunityResolver {
  bool accepts(MusicSource source);
}
