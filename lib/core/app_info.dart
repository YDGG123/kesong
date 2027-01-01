/// 应用版本信息的兜底值；运行时优先读取原生包信息（pubspec.yaml 的 version）。
const String kAppVersion = '1.0.16';
const int kAppBuild = 0;

/// 传入的版本号与构建号，用于更新比较与设置页展示。
class AppVersion {
  const AppVersion({required this.version, required this.build});

  final String version;
  final int build;

  String get label => version;
}

bool _isValidVersion(String value) => value.trim().isNotEmpty;

/// 把版本号统一成不带 v 前缀的字符串。
String normalizeVersionName(String raw) {
  var value = raw.trim();
  if (value.startsWith('v') || value.startsWith('V')) {
    value = value.substring(1);
  }
  return _isValidVersion(value) ? value : '';
}

/// 比较两段语义化版本号：a > b 返回正数。
int compareVersionNames(String a, String b) {
  final left = _versionSegments(a);
  final right = _versionSegments(b);
  final length = left.length > right.length ? left.length : right.length;
  for (var i = 0; i < length; i++) {
    final l = i < left.length ? left[i] : 0;
    final r = i < right.length ? right[i] : 0;
    if (l != r) return l.compareTo(r);
  }
  return 0;
}

List<int> _versionSegments(String raw) {
  final normalized = normalizeVersionName(raw);
  if (normalized.isEmpty) return const <int>[0];
  // 去掉 +build 与 -pre-release 后缀，只按数字段比较。
  final core = normalized.split('+').first.split('-').first;
  return core
      .split('.')
      .map((part) => int.tryParse(part.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0)
      .toList(growable: false);
}

/// 判断远端版本是否比当前版本新：先比版本名，同名再比构建号。
bool isRemoteVersionNewer({
  required String remoteVersion,
  int? remoteBuild,
  required AppVersion current,
}) {
  final byName = compareVersionNames(remoteVersion, current.version);
  if (byName != 0) return byName > 0;
  if (remoteBuild != null) return remoteBuild > current.build;
  return false;
}
