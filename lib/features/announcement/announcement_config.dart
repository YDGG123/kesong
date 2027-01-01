import '../update/update_config.dart' show kIsDevUpdateChannel;

/// 正式通道公告清单：Gitee 发布仓主清单 + GitHub 主仓回退清单。
const String kReleaseAnnouncementUrlsRaw =
    'https://gitee.com/DsgGyida/kesong/raw/main/announcements.json,'
    'https://raw.githubusercontent.com/YDGG123/kesong/main/announcements.json';

/// 开发通道公告清单：只读开发仓库的 announcements-dev.json，与正式通道互不串读。
const String kDevAnnouncementUrlsRaw =
    'https://gitee.com/DsgGyida/kesong-dev/raw/master/announcements-dev.json,'
    'https://raw.githubusercontent.com/YDGG123/kesong-dev/master/announcements-dev.json';

/// 公告清单地址，支持用英文逗号分隔多个（第一个为主地址，其余为回退）。
const String kAnnouncementUrlsRaw = String.fromEnvironment(
  'KESONG_ANNOUNCEMENT_URL',
  defaultValue: kIsDevUpdateChannel
      ? kDevAnnouncementUrlsRaw
      : kReleaseAnnouncementUrlsRaw,
);
