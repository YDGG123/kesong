/// 把字节数转成紧凑的中文体积文案。
String formatUpdateBytes(int? bytes) {
  if (bytes == null || bytes <= 0) return '大小未知';
  const kb = 1024;
  const mb = kb * 1024;
  const gb = mb * 1024;
  if (bytes >= gb) {
    return '${(bytes / gb).toStringAsFixed(2)} GB';
  }
  if (bytes >= mb) {
    final value = bytes / mb;
    final digits = value >= 100 ? 0 : 1;
    return '${value.toStringAsFixed(digits)} MB';
  }
  if (bytes >= kb) {
    final value = bytes / kb;
    final digits = value >= 100 ? 0 : 1;
    return '${value.toStringAsFixed(digits)} KB';
  }
  return '$bytes B';
}
