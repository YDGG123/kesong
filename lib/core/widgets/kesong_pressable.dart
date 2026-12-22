import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/state/app_settings.dart';
import '../../app/theme/tokens.dart';
import '../haptics.dart';

/// 统一的按压缩放反馈。所有可点区域都用它，保证触感与动效一致。
class KesongPressable extends ConsumerStatefulWidget {
  const KesongPressable({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.scale = 0.97,
    this.haptic = true,
    this.behavior = HitTestBehavior.opaque,
    this.semanticLabel,
    this.button = true,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double scale;
  final bool haptic;
  final HitTestBehavior behavior;
  final String? semanticLabel;
  final bool button;

  @override
  ConsumerState<KesongPressable> createState() => _KesongPressableState();
}

class _KesongPressableState extends ConsumerState<KesongPressable> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed == value) return;
    setState(() => _pressed = value);
  }

  void _handleTap() {
    if (widget.haptic && ref.read(appSettingsProvider).hapticsEnabled) {
      KesongHaptics.tap();
    }
    widget.onTap?.call();
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = ref.watch(appSettingsProvider).reduceMotion;
    final enabled = widget.onTap != null || widget.onLongPress != null;
    final targetScale = (widget.scale > 0 && widget.scale < 1)
        ? widget.scale
        : 0.97;

    return Semantics(
      button: widget.button,
      enabled: enabled,
      label: widget.semanticLabel,
      child: GestureDetector(
        behavior: widget.behavior,
        onTapDown: enabled ? (_) => _setPressed(true) : null,
        onTapUp: enabled ? (_) => _setPressed(false) : null,
        onTapCancel: enabled ? () => _setPressed(false) : null,
        onTap: widget.onTap == null ? null : _handleTap,
        onLongPress: widget.onLongPress,
        child: AnimatedScale(
          scale: _pressed && !reduceMotion ? targetScale : 1.0,
          duration: reduceMotion ? Duration.zero : KesongMotion.fast,
          curve: KesongMotion.emphasized,
          child: widget.child,
        ),
      ),
    );
  }
}
