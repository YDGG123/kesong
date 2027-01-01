/// 宿主与原生播放器无法直接播放的加密音频格式。
const Set<String> kEncryptedAudioFormatNames = <String>{
  'ncm',
  'kgm',
  'kgma',
  'vpr',
  'kwm',
  'xm',
  'mg3d',
  'mmp3',
  'bkcmp3',
  'bkcflac',
  'tm0',
  'tm2',
  'tm3',
  'tm6',
  'ofl_en',
};

bool _isEncryptedFormatName(String format) {
  if (format.isEmpty) return false;
  if (format.startsWith('qmc') ||
      format.startsWith('mgg') ||
      format.startsWith('mflac')) {
    return true;
  }
  return kEncryptedAudioFormatNames.contains(format);
}

/// 从 URL 路径末段取当前可见后缀（忽略查询参数、片段和目录名）。
String _urlExtension(String url) {
  final trimmed = url.trim();
  final path =
      Uri.tryParse(trimmed)?.path ?? trimmed.split('?').first.split('#').first;
  final lower = path.toLowerCase();
  final slash = lower.lastIndexOf('/');
  final name = slash >= 0 ? lower.substring(slash + 1) : lower;
  final dot = name.lastIndexOf('.');
  if (dot < 0 || dot == name.length - 1) return '';
  return name.substring(dot + 1);
}

/// 识别加密音频格式：优先信任插件/脚本声明的 `format`，再检查 URL 后缀。
String encryptedAudioFormat({required String url, String format = ''}) {
  final declared = format.trim().toLowerCase().replaceFirst(RegExp(r'^\.'), '');
  if (_isEncryptedFormatName(declared)) return declared;
  final ext = _urlExtension(url);
  if (_isEncryptedFormatName(ext)) return ext;
  return '';
}
