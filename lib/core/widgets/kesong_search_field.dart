import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import 'kesong_pressable.dart';

/// 搜索框：大圆角、聚焦时主色描边，自带清空按钮。
class KesongSearchField extends StatefulWidget {
  const KesongSearchField({
    super.key,
    required this.controller,
    this.focusNode,
    this.hintText = '搜歌名、歌手、专辑',
    this.onChanged,
    this.onSubmitted,
    this.onClear,
    this.autofocus = false,
    this.textInputAction = TextInputAction.search,
    this.height = 52,
    this.radius = KesongRadius.lg,
  });

  final TextEditingController controller;
  final FocusNode? focusNode;
  final String hintText;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final VoidCallback? onClear;
  final bool autofocus;
  final TextInputAction textInputAction;
  final double height;
  final double radius;

  @override
  State<KesongSearchField> createState() => _KesongSearchFieldState();
}

class _KesongSearchFieldState extends State<KesongSearchField> {
  FocusNode? _internalFocus;
  bool _focused = false;

  FocusNode get _focusNode =>
      widget.focusNode ?? (_internalFocus ??= FocusNode());

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_onFocusChanged);
  }

  @override
  void didUpdateWidget(covariant KesongSearchField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode != widget.focusNode) {
      oldWidget.focusNode?.removeListener(_onFocusChanged);
      _internalFocus?.removeListener(_onFocusChanged);
      _focusNode.addListener(_onFocusChanged);
      _focused = _focusNode.hasFocus;
    }
  }

  @override
  void dispose() {
    _focusNode.removeListener(_onFocusChanged);
    _internalFocus?.dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    if (!mounted) return;
    if (_focused != _focusNode.hasFocus) {
      setState(() => _focused = _focusNode.hasFocus);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);

    return AnimatedContainer(
      duration: KesongMotion.normal,
      curve: KesongMotion.standard,
      height: widget.height,
      padding: const EdgeInsets.only(left: KesongSpace.md, right: 6),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(widget.radius),
        border: Border.all(
          color: _focused
              ? colors.accent.withValues(alpha: 0.65)
              : (colors.isJelly
                    ? Color.alphaBlend(colors.line, colors.glassLine)
                    : colors.line),
          width: 1.2,
        ),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: colors.shadowSoft,
            blurRadius: _focused ? 22 : 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Row(
        children: <Widget>[
          Icon(
            Icons.search_rounded,
            size: 22,
            color: _focused ? colors.accentInk : colors.muted,
          ),
          const SizedBox(width: KesongSpace.xs),
          Expanded(
            child: TextField(
              controller: widget.controller,
              focusNode: _focusNode,
              autofocus: widget.autofocus,
              textInputAction: widget.textInputAction,
              style: theme.textTheme.bodyLarge?.copyWith(
                fontSize: 15,
                color: colors.ink,
              ),
              cursorColor: colors.accent,
              cursorWidth: 2,
              cursorRadius: const Radius.circular(2),
              maxLines: 1,
              textAlignVertical: TextAlignVertical.center,
              decoration: InputDecoration(
                isCollapsed: true,
                border: InputBorder.none,
                hintText: widget.hintText,
                hintStyle: theme.textTheme.bodyLarge?.copyWith(
                  fontSize: 15,
                  color: colors.muted.withValues(alpha: 0.85),
                ),
              ),
              onChanged: (value) {
                setState(() {});
                widget.onChanged?.call(value);
              },
              onSubmitted: widget.onSubmitted,
            ),
          ),
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: widget.controller,
            builder: (context, value, _) {
              if (value.text.isEmpty) {
                return const SizedBox(width: 38);
              }
              return Tooltip(
                message: '清空搜索',
                child: KesongPressable(
                  onTap: () {
                    widget.controller.clear();
                    widget.onClear?.call();
                    widget.onChanged?.call('');
                    setState(() {});
                  },
                  semanticLabel: '清空搜索',
                  child: SizedBox(
                    width: 38,
                    height: 40,
                    child: Center(
                      child: Container(
                        width: 22,
                        height: 22,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: colors.surfaceSoft,
                        ),
                        child: Icon(
                          Icons.close_rounded,
                          size: 15,
                          color: colors.inkSoft,
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}
