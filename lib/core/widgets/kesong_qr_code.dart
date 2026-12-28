import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

/// 通用二维码绘制组件：把插件返回的二维码内容绘制成可扫描的二维码。
class KesongQrCode extends StatelessWidget {
  const KesongQrCode({
    super.key,
    required this.data,
    this.size = 168,
    this.semanticLabel = '二维码',
  });

  final String data;
  final double size;
  final String semanticLabel;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: semanticLabel,
      child: QrImageView(
        data: data,
        version: QrVersions.auto,
        errorCorrectionLevel: QrErrorCorrectLevel.M,
        size: size,
        padding: EdgeInsets.zero,
        backgroundColor: Colors.white,
        semanticsLabel: semanticLabel,
        eyeStyle: const QrEyeStyle(
          eyeShape: QrEyeShape.square,
          color: Colors.black,
        ),
        dataModuleStyle: const QrDataModuleStyle(
          dataModuleShape: QrDataModuleShape.square,
          color: Colors.black,
        ),
        errorStateBuilder: (_, _) => Center(
          child: Icon(
            Icons.qr_code_2_rounded,
            size: size * 0.42,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}
