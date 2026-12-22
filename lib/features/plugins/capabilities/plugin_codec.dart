import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../models/plugin_error.dart';

/// `host.codec` 的纯 Dart 实现。
abstract final class PluginCodec {
  static String base64EncodeBytes(Uint8List bytes, {bool urlSafe = false}) {
    if (urlSafe) {
      return base64UrlEncode(bytes).replaceAll('=', '');
    }
    return base64Encode(bytes);
  }

  static Uint8List base64DecodeText(String text) {
    var normalized = text
        .replaceAll(RegExp(r'\s+'), '')
        .replaceAll('-', '+')
        .replaceAll('_', '/');
    while (normalized.length % 4 != 0) {
      normalized += '=';
    }
    try {
      return base64Decode(normalized);
    } on FormatException {
      throw const PluginException(
        PluginErrorCodes.invalidArgument,
        '不是合法的 base64 字符串',
      );
    }
  }

  static String hexEncode(Uint8List bytes) =>
      bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

  static Uint8List hexDecode(String text) {
    final cleaned = text.replaceAll(RegExp(r'\s+'), '');
    if (cleaned.length.isOdd || !RegExp(r'^[0-9a-fA-F]*$').hasMatch(cleaned)) {
      throw const PluginException(
        PluginErrorCodes.invalidArgument,
        '不是合法的十六进制字符串',
      );
    }
    final out = Uint8List(cleaned.length ~/ 2);
    for (var i = 0; i < out.length; i++) {
      out[i] = int.parse(cleaned.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return out;
  }

  static Uint8List utf8Encode(String text) =>
      Uint8List.fromList(utf8.encode(text));

  static String utf8Decode(Uint8List bytes) {
    try {
      return utf8.decode(bytes);
    } on FormatException {
      // 宽松解码：坏字节替换为 U+FFFD
      return utf8.decode(bytes, allowMalformed: true);
    }
  }

  static Uint8List zlibDeflate(Uint8List bytes) =>
      Uint8List.fromList(ZLibCodec().encode(bytes));

  static Uint8List zlibInflate(Uint8List bytes) {
    try {
      return Uint8List.fromList(ZLibCodec().decode(bytes));
    } catch (_) {
      throw const PluginException(
        PluginErrorCodes.invalidArgument,
        'zlib 解压失败',
      );
    }
  }

  static Uint8List gzipCompress(Uint8List bytes) =>
      Uint8List.fromList(gzip.encode(bytes));

  static Uint8List gzipDecompress(Uint8List bytes) {
    try {
      return Uint8List.fromList(gzip.decode(bytes));
    } catch (_) {
      throw const PluginException(
        PluginErrorCodes.invalidArgument,
        'gzip 解压失败',
      );
    }
  }
}
