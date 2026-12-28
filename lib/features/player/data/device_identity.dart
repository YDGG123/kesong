import 'dart:convert';
import 'dart:math';

import 'prefs.dart';

/// 酷狗设备身份：dfid 是设备指纹，mid 是设备号。
///
/// 第一次生成后固定保存，换得太勤会被风控当成异地登录。
class DeviceIdentity {
  const DeviceIdentity({
    required this.dfid,
    required this.mid,
    this.registered = false,
  });

  final String dfid;
  final String mid;

  /// 是否已由服务端下发正式 dfid（设备注册成功后为 true）。
  final bool registered;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'dfid': dfid,
    'mid': mid,
    'registered': registered,
  };

  static DeviceIdentity? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final dfid = raw['dfid'];
    final mid = raw['mid'];
    if (dfid is! String || mid is! String || dfid.isEmpty || mid.isEmpty) {
      return null;
    }
    return DeviceIdentity(
      dfid: dfid,
      mid: mid,
      registered: raw['registered'] == true,
    );
  }
}

const String kDeviceStorageKey = 'kesong.device.v1';
const String kDeviceAlphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';

String randomDeviceString(int length, Random random) {
  final buffer = StringBuffer();
  for (var i = 0; i < length; i++) {
    buffer.write(kDeviceAlphabet[random.nextInt(kDeviceAlphabet.length)]);
  }
  return buffer.toString();
}

/// 读取或创建一份稳定的设备身份。
Future<DeviceIdentity> loadOrCreateDeviceIdentity(
  KeyValueStore store, {
  Random? random,
}) async {
  try {
    final raw = await store.getString(kDeviceStorageKey);
    if (raw != null && raw.isNotEmpty) {
      final parsed = DeviceIdentity.fromJson(jsonDecode(raw));
      if (parsed != null) return parsed;
    }
  } catch (_) {
    // 存的内容坏了就重新生成。
  }
  final rng = random ?? Random.secure();
  final fresh = DeviceIdentity(
    dfid: randomDeviceString(24, rng),
    mid: randomDeviceString(32, rng),
  );
  try {
    await store.setString(kDeviceStorageKey, jsonEncode(fresh.toJson()));
  } catch (_) {
    // 存不下也不影响本次会话。
  }
  return fresh;
}

/// 设备注册成功后保存服务端下发的正式 dfid；之后取流都用它。
Future<DeviceIdentity?> markDeviceRegistered(
  KeyValueStore store,
  String dfid, {
  Random? random,
}) async {
  if (dfid.isEmpty) return null;
  final current = await loadOrCreateDeviceIdentity(store, random: random);
  final next = DeviceIdentity(dfid: dfid, mid: current.mid, registered: true);
  await store.setString(kDeviceStorageKey, jsonEncode(next.toJson()));
  return next;
}
