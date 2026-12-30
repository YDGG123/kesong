import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme/tokens.dart';
import '../../../core/widgets/kesong_icon_button.dart';
import '../../../core/widgets/kesong_image_cache.dart';
import '../../../core/widgets/kesong_image_headers.dart';
import '../../../core/widgets/kesong_mascot.dart';
import '../../../core/widgets/kesong_network_image.dart';
import '../../../core/widgets/kesong_pressable.dart';
import '../../../core/widgets/kesong_responsive.dart';
import '../../../core/widgets/kesong_skeleton.dart';
import '../../../core/widgets/kesong_state_view.dart';
import '../../plugins/auth/plugin_account_manager.dart';
import '../../plugins/capabilities/plugin_comments_adapter.dart';
import '../../plugins/ui/plugin_login_sheet.dart';
import '../comment_count_cache.dart';
import '../comment_draft_store.dart';
import '../comments_controller.dart';
import '../models/song_comment.dart';
import '../models/track.dart';
import 'cover_art.dart';
import 'player_sheets.dart' show showKesongSheet;

/// 打开歌曲评论弹层：竖屏为底部弹层，手机矮横屏自动复用右侧抽屉。
Future<void> showCommentsSheet(BuildContext context, Track track) {
  return showKesongSheet<void>(
    context: context,
    builder: (sheetContext) => _CommentsSheet(track: track),
  );
}

/// 评论时间：1 分钟内「刚刚」，其后按分钟/小时/天/周，超过 30 天显示日期。
String formatCommentTime(int createdAtMs, {DateTime? now}) {
  if (createdAtMs <= 0) return '';
  final current = now ?? DateTime.now();
  final created = DateTime.fromMillisecondsSinceEpoch(createdAtMs);
  final diff = current.difference(created);
  if (diff.isNegative || diff.inMinutes < 1) return '刚刚';
  if (diff.inMinutes < 60) return '${diff.inMinutes} 分钟前';
  if (diff.inHours < 24) return '${diff.inHours} 小时前';
  if (diff.inDays < 30) {
    if (diff.inDays < 7) return '${diff.inDays} 天前';
    return '${diff.inDays ~/ 7} 周前';
  }
  String two(int v) => v.toString().padLeft(2, '0');
  if (created.year == current.year) {
    return '${two(created.month)}-${two(created.day)}';
  }
  return '${created.year}-${two(created.month)}-${two(created.day)}';
}

String _groupThousands(int value) {
  final digits = value.abs().toString();
  final out = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) out.write(',');
    out.write(digits[i]);
  }
  return '${value < 0 ? '-' : ''}$out';
}

/// 点赞数：不足 1 万显示千分位，1 万以上显示「x.x 万」。
String formatCommentLikeCount(int value) {
  if (value <= 0) return '0';
  if (value < 10000) return _groupThousands(value);
  if (value < 100000000) {
    return '${(value / 10000).toStringAsFixed(1)} 万';
  }
  return '${(value / 100000000).toStringAsFixed(1)} 亿';
}

String formatCommentTotal(int value) => '共 ${_groupThousands(value)} 条';

String _compactCount(double value) {
  final text = value.toStringAsFixed(1);
  return text.endsWith('.0') ? text.substring(0, text.length - 2) : text;
}

/// 播放页评论数角标：0 / null 隐藏，1–9999 显示原数字，1 万以上显示「x.x万」。
String? formatCommentCountBadge(int? value) {
  if (value == null || value <= 0) return null;
  if (value < 10000) return '$value';
  if (value < 100000000) return '${_compactCount(value / 10000)}万';
  return '${_compactCount(value / 100000000)}亿';
}

class _CommentsSheet extends ConsumerStatefulWidget {
  const _CommentsSheet({required this.track});

  final Track track;

  @override
  ConsumerState<_CommentsSheet> createState() => _CommentsSheetState();
}

class _CommentsSheetState extends ConsumerState<_CommentsSheet> {
  late final CommentsController _controller;
  late final ScrollController _scroll;
  late final TextEditingController _input;
  late final FocusNode _inputFocus;
  late final CommentDraftStore _draftStore;
  Timer? _draftDebounce;
  bool _restoredDraft = false;
  int? _lastReportedTotal;
  int _inputLength = 0;

  String get _trackRef =>
      widget.track.ref.isEmpty ? widget.track.id : widget.track.ref;

  @override
  void initState() {
    super.initState();
    final gateway = ref.read(pluginCommentsGatewayProvider);
    final track = widget.track;
    _draftStore = ref.read(commentDraftStoreProvider);
    _controller = CommentsController(
      fetchComments: (sort, {String cursor = '', int limit = 20}) =>
          gateway.getComments(track, sort, cursor: cursor, limit: limit),
      fetchReplies: (commentId, {String cursor = '', int limit = 10}) =>
          gateway.getReplies(track, commentId, cursor: cursor, limit: limit),
      postComment: (content) => gateway.postComment(track, content),
      postReply: (parentId, content) =>
          gateway.postReply(track, parentId, content),
      deleteComment: (commentId) => gateway.deleteComment(track, commentId),
      likeComment: (commentId, liked) =>
          gateway.likeComment(track, commentId, liked),
    );
    _controller.addListener(_onControllerChanged);
    _scroll = ScrollController()..addListener(_onScroll);
    _input = TextEditingController()..addListener(_onInputChanged);
    _inputFocus = FocusNode();
    Future<void>.microtask(() {
      if (mounted) _controller.start();
    });
    unawaited(_loadDraft());
  }

  @override
  void dispose() {
    _draftDebounce?.cancel();
    if (_controller.replyTarget == null) {
      final text = _input.text;
      if (text.trim().isEmpty) {
        unawaited(_draftStore.clear(widget.track.source.id, _trackRef));
      } else {
        unawaited(_draftStore.save(widget.track.source.id, _trackRef, text));
      }
    }
    _controller.removeListener(_onControllerChanged);
    _controller.dispose();
    _scroll.dispose();
    _input.removeListener(_onInputChanged);
    _input.dispose();
    _inputFocus.dispose();
    super.dispose();
  }

  Future<void> _loadDraft() async {
    final text = await _draftStore.load(widget.track.source.id, _trackRef);
    if (!mounted || text == null || text.trim().isEmpty) return;
    if (_input.text.isNotEmpty || _controller.replyTarget != null) return;
    _input.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    if (mounted) setState(() => _restoredDraft = true);
  }

  void _scheduleDraftSave(String raw) {
    if (_controller.replyTarget != null) return;
    _draftDebounce?.cancel();
    _draftDebounce = Timer(const Duration(milliseconds: 350), () {
      if (!mounted || _controller.replyTarget != null) return;
      final text = _input.text;
      if (text.trim().isEmpty) {
        unawaited(_draftStore.clear(widget.track.source.id, _trackRef));
      } else {
        unawaited(_draftStore.save(widget.track.source.id, _trackRef, text));
      }
    });
  }

  Future<void> _clearDraftFromUi() async {
    _draftDebounce?.cancel();
    _input.clear();
    await _draftStore.clear(widget.track.source.id, _trackRef);
    if (!mounted) return;
    setState(() => _restoredDraft = false);
  }

  void _onControllerChanged() {
    final total = _controller.total;
    if (total != null && total != _lastReportedTotal) {
      _lastReportedTotal = total;
      ref
          .read(commentCountCacheProvider)
          .write(widget.track.source.id, _trackRef, total);
    }
    if (mounted) setState(() {});
  }

  void _onInputChanged() {
    final raw = _input.text;
    final length = raw.runes.length;
    if (length != _inputLength) _inputLength = length;
    if (_controller.postError != null && raw.trim().isNotEmpty) {
      _controller.clearPostError();
    }
    if (raw.trim().isEmpty && _restoredDraft) _restoredDraft = false;
    _scheduleDraftSave(raw);
    if (mounted) setState(() {});
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    if (!position.hasContentDimensions) return;
    if (position.pixels >= position.maxScrollExtent - 160) {
      _controller.loadMore();
    }
  }

  void _close() {
    Navigator.of(context).maybePop();
  }

  void _changeSort(CommentSort sort) {
    if (sort == _controller.sort) return;
    if (_scroll.hasClients) _scroll.jumpTo(0);
    _controller.selectSort(sort);
  }

  Future<void> _send() async {
    final c = _controller;
    if (c.submitting) return;
    final text = _input.text;
    final target = c.replyTarget;
    final failure = target != null
        ? await c.submitReply(target.id, text)
        : await c.submitPost(text);
    if (!mounted) return;
    if (failure == null) {
      if (target == null) {
        _draftDebounce?.cancel();
        _restoredDraft = false;
        await _draftStore.clear(widget.track.source.id, _trackRef);
      }
      _input.clear();
      _inputFocus.unfocus();
    }
  }

  Future<void> _toggleLike(
    SongComment comment, {
    String? parentId,
    required bool loggedIn,
    required String shortSource,
  }) async {
    if (!loggedIn) {
      await _goLogin(shortSource);
      return;
    }
    final failure = await _controller.toggleLike(
      comment.id,
      parentId: parentId,
    );
    if (!mounted || failure == null) return;
    if (failure.code == 'auth-required') {
      await _goLogin(shortSource);
      return;
    }
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(milliseconds: 1800),
          content: Text(failure.message),
        ),
      );
  }

  void _beginReply(SongComment comment) {
    _controller.beginReply(comment);
    _inputFocus.requestFocus();
  }

  Future<void> _confirmDelete(SongComment comment, {String? parentId}) async {
    final colors = KesongColors.of(context);
    final isReply = parentId != null && parentId.isNotEmpty;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('删除这条评论？'),
        content: Text(isReply ? '删除后无法恢复。' : '删除后无法恢复，这条评论下的回复也会一并消失。'),
        actions: <Widget>[
          TextButton(
            key: const ValueKey<String>('comment-delete-cancel'),
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            key: const ValueKey<String>('comment-delete-confirm'),
            style: TextButton.styleFrom(foregroundColor: colors.danger),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final failure = await _controller.removeComment(
      comment.id,
      parentId: parentId,
    );
    if (!mounted || failure == null) return;
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(failure)));
  }

  Future<void> _goLogin(String shortSource) async {
    final sourceId = widget.track.source.id;
    final accounts = ref.read(pluginAccountManagerProvider.notifier);
    final pluginId = accounts.pluginIdForSource(sourceId);
    if (pluginId == null) {
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text('请先到「设置 › 插件」里启用$shortSource账号插件')),
        );
      return;
    }
    final record = await showPluginLoginSheet(
      context,
      pluginId: pluginId,
      sourceId: sourceId,
      sourceName: widget.track.source.label,
    );
    if (record != null && mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final compactLandscape = kesongIsCompactLandscape(context);
    final c = _controller;
    final sourceId = widget.track.source.id;
    final sourceLabel = widget.track.source.label;
    final shortSource = sourceId == 'netease' ? '网易云' : sourceLabel;
    final loggedIn = ref.watch(
      pluginAccountManagerProvider.select(
        (state) => state.accounts.containsKey(sourceId),
      ),
    );
    final gateway = ref.watch(pluginCommentsGatewayProvider);
    final canPost = gateway.supportsPosting(sourceId);
    final canViewReplies = gateway.supportsViewingReplies(sourceId);
    final canReply =
        loggedIn && canViewReplies && gateway.supportsReplying(sourceId);
    final canDelete = loggedIn && gateway.supportsDeleting(sourceId);
    final canLike = gateway.supportsLiking(sourceId);
    final keyboardInset = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: keyboardInset),
      child: FractionallySizedBox(
        heightFactor: compactLandscape ? 1.0 : 0.86,
        child: Column(
          children: <Widget>[
            if (!compactLandscape) ...<Widget>[
              const SizedBox(height: 10),
              Container(
                width: 38,
                height: 4.5,
                decoration: BoxDecoration(
                  color: colors.line,
                  borderRadius: BorderRadius.circular(KesongRadius.pill),
                ),
              ),
              const SizedBox(height: 6),
            ],
            Padding(
              padding: EdgeInsets.fromLTRB(
                KesongSpace.xl,
                compactLandscape ? 14 : 4,
                KesongSpace.sm,
                0,
              ),
              child: Row(
                children: <Widget>[
                  Text(
                    '评论',
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(width: KesongSpace.sm),
                  Container(
                    height: 24,
                    padding: const EdgeInsets.symmetric(horizontal: 9),
                    decoration: BoxDecoration(
                      color: colors.accentSoft,
                      borderRadius: BorderRadius.circular(KesongRadius.pill),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Icon(
                          Icons.cloud_rounded,
                          size: 13,
                          color: colors.accentInk,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          shortSource,
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            color: colors.accentInk,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Spacer(),
                  KesongIconButton(
                    key: const ValueKey<String>('comments-close'),
                    icon: Icons.close_rounded,
                    iconSize: 20,
                    tooltip: '关闭评论',
                    filled: false,
                    onTap: _close,
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                KesongSpace.xl,
                KesongSpace.xs,
                KesongSpace.xl,
                KesongSpace.xs,
              ),
              child: Row(
                children: <Widget>[
                  KesongCoverArt(
                    cover: widget.track.cover,
                    size: 38,
                    radius: 11,
                  ),
                  const SizedBox(width: KesongSpace.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          widget.track.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 1),
                        Text(
                          '${widget.track.artist} · $sourceLabel',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontSize: 12.5,
                            color: colors.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                KesongSpace.xl,
                KesongSpace.xs,
                KesongSpace.xl,
                KesongSpace.sm,
              ),
              child: Row(
                children: <Widget>[
                  _CommentSortSegment(
                    sort: c.sort,
                    enabled: !c.loading,
                    onChanged: _changeSort,
                  ),
                  const Spacer(),
                  if (c.total != null && c.total! > 0)
                    Text(
                      formatCommentTotal(c.total!),
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: colors.muted,
                      ),
                    ),
                ],
              ),
            ),
            Divider(height: 1, thickness: 1, color: colors.lineSoft),
            Expanded(
              child: _buildBody(
                compactLandscape,
                canReply: canReply,
                canViewReplies: canViewReplies,
                canDelete: canDelete,
                canLike: canLike,
                loggedIn: loggedIn,
                shortSource: shortSource,
              ),
            ),
            if (canPost)
              _buildComposer(
                loggedIn: loggedIn,
                compactLandscape: compactLandscape,
                shortSource: shortSource,
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildComposer({
    required bool loggedIn,
    required bool compactLandscape,
    required String shortSource,
  }) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final c = _controller;
    final bottomPad = compactLandscape ? 8.0 : 10.0;
    if (!loggedIn) {
      return Container(
        decoration: BoxDecoration(
          color: colors.surfaceSolid,
          border: Border(top: BorderSide(color: colors.line)),
        ),
        padding: EdgeInsets.fromLTRB(
          KesongSpace.xl,
          8,
          KesongSpace.xl,
          bottomPad,
        ),
        child: KesongPressable(
          key: const ValueKey<String>('comment-login-bar'),
          onTap: () => _goLogin(shortSource),
          haptic: false,
          scale: 0.98,
          semanticLabel: '登录$shortSource后发表评论',
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: KesongTouch.minTarget),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: colors.surface,
                borderRadius: BorderRadius.circular(19),
                border: Border.all(color: colors.line),
              ),
              child: Row(
                children: <Widget>[
                  Icon(Icons.lock_rounded, size: 16, color: colors.accentInk),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '登录$shortSource后发表评论',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: colors.inkSoft,
                      ),
                    ),
                  ),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 18,
                    color: colors.accentInk,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    final target = c.replyTarget;
    final trimmed = _input.text.trim();
    final overLimit = _inputLength > kCommentMaxLength;
    final canSend = !c.submitting && trimmed.isNotEmpty && !overLimit;
    return Container(
      decoration: BoxDecoration(
        color: colors.surfaceSolid,
        border: Border(top: BorderSide(color: colors.line)),
      ),
      padding: EdgeInsets.fromLTRB(
        KesongSpace.xl,
        8,
        KesongSpace.xl,
        bottomPad,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (_restoredDraft && target == null)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                key: const ValueKey<String>('comment-draft-hint'),
                children: <Widget>[
                  Icon(Icons.edit_rounded, size: 13, color: colors.accentInk),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      '已恢复上次草稿',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: colors.muted,
                      ),
                    ),
                  ),
                  KesongPressable(
                    key: const ValueKey<String>('comment-draft-clear'),
                    onTap: _clearDraftFromUi,
                    haptic: false,
                    scale: 0.94,
                    semanticLabel: '清空评论草稿',
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        minHeight: 28,
                        minWidth: 44,
                      ),
                      child: Center(
                        widthFactor: 1,
                        child: Text(
                          '清空',
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                            color: colors.accentInk,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (c.postError != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                key: const ValueKey<String>('comment-composer-error'),
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Icon(
                    Icons.warning_amber_rounded,
                    size: 16,
                    color: colors.danger,
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      c.postError!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 12.5,
                        height: 1.4,
                        fontWeight: FontWeight.w700,
                        color: colors.danger,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (target != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Align(
                alignment: Alignment.centerLeft,
                child: KesongPressable(
                  key: const ValueKey<String>('comment-reply-chip'),
                  onTap: c.cancelReply,
                  haptic: false,
                  scale: 0.96,
                  semanticLabel: '取消回复 ${target.nickname}',
                  child: Container(
                    height: 28,
                    padding: const EdgeInsets.only(left: 10, right: 7),
                    decoration: BoxDecoration(
                      color: colors.accentSoft,
                      borderRadius: BorderRadius.circular(KesongRadius.pill),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 190),
                          child: Text(
                            '回复 @${target.nickname}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w800,
                              color: colors.accentInk,
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        Icon(
                          Icons.close_rounded,
                          size: 14,
                          color: colors.accentInk,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              Expanded(
                child: Container(
                  key: const ValueKey<String>('comment-composer-field-box'),
                  decoration: BoxDecoration(
                    color: colors.surface,
                    borderRadius: BorderRadius.circular(19),
                    border: Border.all(
                      color: c.postError != null ? colors.danger : colors.line,
                    ),
                  ),
                  child: Stack(
                    children: <Widget>[
                      TextField(
                        key: const ValueKey<String>('comment-composer-field'),
                        controller: _input,
                        focusNode: _inputFocus,
                        enabled: !c.submitting,
                        minLines: 1,
                        maxLines: 4,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontSize: 15,
                          height: 1.45,
                          fontWeight: FontWeight.w500,
                          color: colors.ink,
                        ),
                        cursorColor: colors.accent,
                        decoration: InputDecoration(
                          isDense: true,
                          border: InputBorder.none,
                          contentPadding: const EdgeInsets.fromLTRB(
                            12,
                            5,
                            12,
                            18,
                          ),
                          hintText: target != null
                              ? '回复 @${target.nickname}…'
                              : '说点什么…',
                          hintStyle: theme.textTheme.bodyMedium?.copyWith(
                            fontSize: 15,
                            fontWeight: FontWeight.w500,
                            color: colors.muted,
                          ),
                        ),
                      ),
                      Positioned(
                        right: 10,
                        bottom: 4,
                        child: ExcludeSemantics(
                          child: Text(
                            '$_inputLength/$kCommentMaxLength',
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: overLimit ? colors.danger : colors.muted,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              KesongPressable(
                key: const ValueKey<String>('comment-composer-send'),
                onTap: canSend ? _send : null,
                haptic: canSend,
                scale: 0.95,
                semanticLabel: target != null ? '回复评论' : '发送评论',
                child: AnimatedContainer(
                  duration: KesongMotion.fast,
                  curve: KesongMotion.emphasized,
                  height: 48,
                  constraints: const BoxConstraints(minWidth: 66),
                  padding: const EdgeInsets.symmetric(horizontal: 13),
                  decoration: BoxDecoration(
                    color: canSend ? colors.accent : colors.surfaceSoft,
                    borderRadius: BorderRadius.circular(KesongRadius.pill),
                    border: Border.all(
                      color: canSend ? Colors.transparent : colors.line,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: <Widget>[
                      if (c.submitting)
                        SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: colors.muted,
                          ),
                        )
                      else ...<Widget>[
                        Icon(
                          Icons.send_rounded,
                          size: 15,
                          color: canSend ? colors.onAccent : colors.muted,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          target != null ? '回复' : '发送',
                          style: theme.textTheme.labelMedium?.copyWith(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            color: canSend ? colors.onAccent : colors.muted,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildBody(
    bool compactLandscape, {
    required bool canReply,
    required bool canViewReplies,
    required bool canDelete,
    required bool canLike,
    required bool loggedIn,
    required String shortSource,
  }) {
    final c = _controller;
    if (!c.hasLoadedOnce && c.error == null) {
      return const _CommentsSkeleton();
    }
    if (c.error != null && c.items.isEmpty && !c.loading) {
      final needsLogin = c.errorCode == 'auth-required';
      return KesongStateView(
        icon: needsLogin ? Icons.lock_outline_rounded : Icons.cloud_off_rounded,
        mascot: KesongMascotPose.sleep,
        compact: true,
        title: needsLogin ? '查看评论需要先在$shortSource登录' : '评论没加载出来',
        message: needsLogin
            ? '在插件页登录$shortSource账号后，再回来看看评论吧。'
            : (c.error ?? '网络开小差了，稍后再试试。'),
        actionLabel: '重试',
        actionIcon: Icons.refresh_rounded,
        onAction: c.retry,
      );
    }
    if (c.loading && c.items.isEmpty) {
      return const _CommentsSkeleton();
    }
    if (c.items.isEmpty) {
      return KesongStateView(
        icon: Icons.chat_bubble_outline_rounded,
        mascot: KesongMascotPose.sleep,
        compact: true,
        title: '还没有评论',
        message: loggedIn
            ? '这首歌还没有评论，来说第一句吧。'
            : '这首歌暂时还没有评论，去$shortSource写第一条吧。',
      );
    }
    return ListView.builder(
      key: const ValueKey<String>('comments-list'),
      controller: _scroll,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: EdgeInsets.fromLTRB(
        KesongSpace.xl,
        KesongSpace.md,
        KesongSpace.xl,
        compactLandscape ? KesongSpace.md : KesongSpace.lg,
      ),
      itemCount: c.items.length + 1,
      itemBuilder: (context, index) {
        if (index == c.items.length) {
          return _CommentsFooter(
            loadingMore: c.loadingMore,
            error: c.loadMoreError,
            hasMore: c.hasMore,
            onRetry: c.retry,
            onLoadMore: c.loadMore,
          );
        }
        final comment = c.items[index];
        return _CommentItem(
          key: ValueKey<String>('comment-${comment.id}'),
          comment: comment,
          canViewReplies: canViewReplies,
          replies: c.repliesOf(comment.id),
          onToggleReplies: () => c.toggleReplies(comment.id),
          onRetryReplies: () => c.retryReplies(comment.id),
          onLoadMoreReplies: () => c.loadMoreReplies(comment.id),
          onReply: canReply ? () => _beginReply(comment) : null,
          onDelete: canDelete && comment.canDelete
              ? () => _confirmDelete(comment)
              : null,
          deleting: c.deletingId == comment.id,
          deletingId: c.deletingId,
          onDeleteReply: canDelete
              ? (reply) => _confirmDelete(reply, parentId: comment.id)
              : null,
          onLike: canLike
              ? () => _toggleLike(
                  comment,
                  loggedIn: loggedIn,
                  shortSource: shortSource,
                )
              : null,
          liking: c.isLiking(comment.id),
          onLikeReply: canLike
              ? (reply) => _toggleLike(
                  reply,
                  parentId: comment.id,
                  loggedIn: loggedIn,
                  shortSource: shortSource,
                )
              : null,
          isLiking: c.isLiking,
        );
      },
    );
  }
}

class _CommentSortSegment extends StatelessWidget {
  const _CommentSortSegment({
    required this.sort,
    required this.enabled,
    required this.onChanged,
  });

  final CommentSort sort;
  final bool enabled;
  final ValueChanged<CommentSort> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    return Container(
      height: 38,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: colors.glass,
        borderRadius: BorderRadius.circular(KesongRadius.pill),
        border: Border.all(color: colors.glassLine),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          _CommentSortTab(
            key: const ValueKey<String>('comments-sort-hot'),
            label: '最热',
            icon: Icons.local_fire_department_rounded,
            selected: sort == CommentSort.hot,
            enabled: enabled,
            onTap: () => onChanged(CommentSort.hot),
          ),
          const SizedBox(width: 2),
          _CommentSortTab(
            key: const ValueKey<String>('comments-sort-latest'),
            label: '最新',
            icon: Icons.schedule_rounded,
            selected: sort == CommentSort.latest,
            enabled: enabled,
            onTap: () => onChanged(CommentSort.latest),
          ),
        ],
      ),
    );
  }
}

class _CommentSortTab extends StatelessWidget {
  const _CommentSortTab({
    super.key,
    required this.label,
    required this.icon,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final fg = selected ? colors.onAccent : colors.muted;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: KesongPressable(
        onTap: enabled ? onTap : null,
        haptic: false,
        scale: 0.95,
        child: AnimatedContainer(
          duration: KesongMotion.fast,
          curve: KesongMotion.emphasized,
          height: 30,
          constraints: const BoxConstraints(minWidth: 68),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: selected ? colors.accent : Colors.transparent,
            borderRadius: BorderRadius.circular(KesongRadius.pill),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              Icon(icon, size: 15, color: fg),
              const SizedBox(width: 4),
              Text(
                label,
                style: theme.textTheme.labelMedium?.copyWith(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w800,
                  color: fg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CommentItem extends StatelessWidget {
  const _CommentItem({
    super.key,
    required this.comment,
    this.canViewReplies = true,
    required this.replies,
    required this.onToggleReplies,
    required this.onRetryReplies,
    required this.onLoadMoreReplies,
    this.onReply,
    this.onDelete,
    this.deleting = false,
    this.deletingId,
    this.onDeleteReply,
    this.onLike,
    this.liking = false,
    this.onLikeReply,
    this.isLiking,
  });

  final SongComment comment;
  final bool canViewReplies;
  final CommentReplyBlock? replies;
  final VoidCallback onToggleReplies;
  final VoidCallback onRetryReplies;
  final VoidCallback onLoadMoreReplies;
  final VoidCallback? onReply;
  final VoidCallback? onDelete;
  final bool deleting;
  final String? deletingId;
  final ValueChanged<SongComment>? onDeleteReply;
  final VoidCallback? onLike;
  final bool liking;
  final ValueChanged<SongComment>? onLikeReply;
  final bool Function(String commentId)? isLiking;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final block = replies;
    final expanded = block?.expanded == true;
    final replyCount = comment.replyCount;
    final showReplyEntry =
        canViewReplies && (replyCount == null || replyCount > 0 || expanded);
    final replyLabel = replyCount != null && replyCount > 0
        ? '$replyCount 条回复'
        : '回复';
    final time = formatCommentTime(comment.createdAtMs);
    final likedCount = comment.likedCount;
    return Padding(
      padding: const EdgeInsets.only(bottom: KesongSpace.md),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          _CommentAvatar(
            nickname: comment.nickname,
            avatarUrl: comment.avatarUrl,
            size: 38,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Flexible(
                      child: Text(
                        comment.nickname,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w800,
                          color: colors.ink,
                        ),
                      ),
                    ),
                    if (time.isNotEmpty) ...<Widget>[
                      const SizedBox(width: 6),
                      Text(
                        time,
                        maxLines: 1,
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontSize: 12,
                          color: colors.muted,
                        ),
                      ),
                    ],
                    if (onDelete != null) ...<Widget>[
                      const Spacer(),
                      _CommentDeleteAction(
                        key: ValueKey<String>('comment-delete-${comment.id}'),
                        deleting: deleting,
                        onTap: onDelete,
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 4),
                SelectionArea(
                  key: ValueKey<String>('comment-selectable-${comment.id}'),
                  child: Text(
                    comment.content,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontSize: 15.5,
                      height: 1.56,
                      fontWeight: FontWeight.w500,
                      color: colors.inkSoft,
                    ),
                  ),
                ),
                const SizedBox(height: 2),
                Row(
                  children: <Widget>[
                    if (onLike != null || likedCount != null) ...<Widget>[
                      _CommentLikeButton(
                        comment: comment,
                        onTap: onLike,
                        liking: liking,
                      ),
                      const SizedBox(width: 6),
                    ],
                    if (showReplyEntry)
                      KesongPressable(
                        key: ValueKey<String>('comment-replies-${comment.id}'),
                        onTap: onToggleReplies,
                        haptic: false,
                        scale: 0.96,
                        semanticLabel: '$replyLabel，${expanded ? '收起' : '展开'}',
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(
                            minHeight: KesongTouch.minTarget,
                            minWidth: KesongTouch.minTarget,
                          ),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            widthFactor: 1,
                            heightFactor: 1,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Text(
                                  replyLabel,
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w800,
                                    color: colors.accentInk,
                                  ),
                                ),
                                const SizedBox(width: 2),
                                Icon(
                                  expanded
                                      ? Icons.keyboard_arrow_up_rounded
                                      : Icons.keyboard_arrow_down_rounded,
                                  size: 16,
                                  color: colors.accentInk,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                if (block != null && block.expanded)
                  _RepliesBlock(
                    comment: comment,
                    block: block,
                    onRetry: onRetryReplies,
                    onLoadMore: onLoadMoreReplies,
                    onReply: onReply,
                    onDeleteReply: onDeleteReply,
                    deletingId: deletingId,
                    onLikeReply: onLikeReply,
                    isLiking: isLiking,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _RepliesBlock extends StatelessWidget {
  const _RepliesBlock({
    required this.comment,
    required this.block,
    required this.onRetry,
    required this.onLoadMore,
    this.onReply,
    this.onDeleteReply,
    this.deletingId,
    this.onLikeReply,
    this.isLiking,
  });

  final SongComment comment;
  final CommentReplyBlock block;
  final VoidCallback onRetry;
  final VoidCallback onLoadMore;
  final VoidCallback? onReply;
  final ValueChanged<SongComment>? onDeleteReply;
  final String? deletingId;
  final ValueChanged<SongComment>? onLikeReply;
  final bool Function(String commentId)? isLiking;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final items = block.items;
    final total = block.total ?? comment.replyCount;
    final remaining = total != null ? math.max(0, total - items.length) : null;
    final moreLabel = remaining != null && remaining > 0
        ? '查看其余 $remaining 条回复'
        : '查看更多回复';
    return Container(
      margin: const EdgeInsets.only(top: 4),
      padding: const EdgeInsets.fromLTRB(10, 9, 10, 6),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: colors.lineSoft),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (block.loading && items.isEmpty) ...<Widget>[
            _ReplySkeletonLine(widthFactor: 0.82),
            const SizedBox(height: 8),
            _ReplySkeletonLine(widthFactor: 0.64),
          ] else if (block.error != null && items.isEmpty)
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      block.error ?? '回复加载失败',
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 13,
                        color: colors.muted,
                      ),
                    ),
                  ),
                  KesongPressable(
                    key: ValueKey<String>(
                      'comment-replies-retry-${comment.id}',
                    ),
                    onTap: onRetry,
                    haptic: false,
                    semanticLabel: '重试加载回复',
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        minHeight: KesongTouch.minTarget,
                        minWidth: KesongTouch.minTarget,
                      ),
                      child: Center(
                        widthFactor: 1,
                        child: Text(
                          '重试',
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: colors.accentInk,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            )
          else ...<Widget>[
            for (var i = 0; i < items.length; i++) ...<Widget>[
              if (i > 0) const SizedBox(height: 8),
              _ReplyRow(
                reply: items[i],
                deleting: deletingId == items[i].id,
                onDelete: onDeleteReply != null && items[i].canDelete
                    ? () => onDeleteReply!(items[i])
                    : null,
                onLike: onLikeReply != null
                    ? () => onLikeReply!(items[i])
                    : null,
                liking: isLiking?.call(items[i].id) == true,
              ),
            ],
          ],
          if (items.isNotEmpty && block.loadingMore) ...<Widget>[
            const SizedBox(height: 8),
            Row(
              children: <Widget>[
                SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.8,
                    color: colors.accent,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  '正在加载更多回复…',
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: 12.5,
                    color: colors.muted,
                  ),
                ),
              ],
            ),
          ] else if (items.isNotEmpty && block.moreError != null) ...<Widget>[
            const SizedBox(height: 4),
            KesongPressable(
              key: ValueKey<String>('comment-replies-more-retry-${comment.id}'),
              onTap: onRetry,
              haptic: false,
              semanticLabel: '重试加载更多回复',
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  minHeight: KesongTouch.minTarget,
                  minWidth: KesongTouch.minTarget,
                ),
                child: Align(
                  alignment: Alignment.centerLeft,
                  widthFactor: 1,
                  child: Text(
                    '加载失败，点击重试',
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: colors.danger,
                    ),
                  ),
                ),
              ),
            ),
          ] else if (items.isNotEmpty && block.hasMore) ...<Widget>[
            KesongPressable(
              key: ValueKey<String>('comment-replies-more-${comment.id}'),
              onTap: onLoadMore,
              haptic: false,
              semanticLabel: moreLabel,
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  minHeight: KesongTouch.minTarget,
                  minWidth: KesongTouch.minTarget,
                ),
                child: Align(
                  alignment: Alignment.centerLeft,
                  widthFactor: 1,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        moreLabel,
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: colors.accentInk,
                        ),
                      ),
                      const SizedBox(width: 2),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 16,
                        color: colors.accentInk,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
          if (onReply != null) ...<Widget>[
            const SizedBox(height: 4),
            Divider(height: 1, thickness: 1, color: colors.lineSoft),
            KesongPressable(
              key: ValueKey<String>('comment-reply-entry-${comment.id}'),
              onTap: onReply,
              haptic: false,
              scale: 0.98,
              semanticLabel: '回复 ${comment.nickname}',
              child: SizedBox(
                height: 42,
                width: double.infinity,
                child: Row(
                  children: <Widget>[
                    Icon(
                      Icons.chat_bubble_outline_rounded,
                      size: 15,
                      color: colors.accentInk,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '回复 @${comment.nickname}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          color: colors.accentInk,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ReplySkeletonLine extends StatelessWidget {
  const _ReplySkeletonLine({required this.widthFactor});

  final double widthFactor;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        const KesongSkeleton(width: 24, height: 24, shape: BoxShape.circle),
        const SizedBox(width: 8),
        Expanded(
          child: FractionallySizedBox(
            alignment: Alignment.centerLeft,
            widthFactor: widthFactor,
            child: const KesongSkeleton(height: 12, radius: KesongRadius.xs),
          ),
        ),
      ],
    );
  }
}

class _ReplyRow extends StatelessWidget {
  const _ReplyRow({
    required this.reply,
    this.deleting = false,
    this.onDelete,
    this.onLike,
    this.liking = false,
  });

  final SongComment reply;
  final bool deleting;
  final VoidCallback? onDelete;
  final VoidCallback? onLike;
  final bool liking;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final time = formatCommentTime(reply.createdAtMs);
    final replyToName = reply.replyTo?.nickname.trim() ?? '';
    final base = theme.textTheme.bodySmall?.copyWith(
      fontSize: 14,
      height: 1.56,
      fontWeight: FontWeight.w500,
      color: colors.inkSoft,
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: _CommentAvatar(
            nickname: reply.nickname,
            avatarUrl: reply.avatarUrl,
            size: 24,
          ),
        ),
        const SizedBox(width: 7),
        Expanded(
          child: SelectionArea(
            key: ValueKey<String>('comment-reply-selectable-${reply.id}'),
            child: Text.rich(
              TextSpan(
                style: base,
                children: <InlineSpan>[
                  TextSpan(
                    text: reply.nickname,
                    style: base?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: colors.ink,
                    ),
                  ),
                  if (replyToName.isNotEmpty) ...<InlineSpan>[
                    TextSpan(
                      text: ' 回复 ',
                      style: base?.copyWith(color: colors.muted),
                    ),
                    TextSpan(
                      text: replyToName,
                      style: base?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: colors.accentInk,
                      ),
                    ),
                  ],
                  TextSpan(text: '：${reply.content}'),
                  if (time.isNotEmpty)
                    TextSpan(
                      text: '  $time',
                      style: base?.copyWith(
                        fontSize: 11.5,
                        color: colors.muted,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        if (onLike != null || reply.likedCount != null)
          Padding(
            padding: const EdgeInsets.only(left: 2),
            child: _CommentLikeButton(
              comment: reply,
              compact: true,
              onTap: onLike,
              liking: liking,
            ),
          ),
        if (onDelete != null)
          Padding(
            padding: const EdgeInsets.only(top: 2, left: 2),
            child: _CommentDeleteAction(
              key: ValueKey<String>('comment-reply-delete-${reply.id}'),
              deleting: deleting,
              onTap: onDelete,
            ),
          ),
      ],
    );
  }
}

/// 评论点赞按钮：主楼和楼中楼共用；可点时乐观切换，只读时仅展示。
class _CommentLikeButton extends StatelessWidget {
  const _CommentLikeButton({
    required this.comment,
    this.compact = false,
    this.onTap,
    this.liking = false,
  });

  final SongComment comment;
  final bool compact;
  final VoidCallback? onTap;
  final bool liking;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final liked = comment.liked == true;
    final count = comment.likedCount;
    if (onTap == null && count == null) return const SizedBox.shrink();
    final label = formatCommentLikeCount(count ?? 0);
    final iconSize = compact ? 13.0 : 15.0;
    final content = Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (liking && onTap != null)
          SizedBox(
            width: iconSize,
            height: iconSize,
            child: CircularProgressIndicator(
              strokeWidth: 1.8,
              color: liked ? colors.accentDeep : colors.muted,
            ),
          )
        else
          Icon(
            liked ? Icons.thumb_up_alt_rounded : Icons.thumb_up_alt_outlined,
            size: iconSize,
            color: liked ? colors.accentDeep : colors.muted,
          ),
        if (count != null) ...<Widget>[
          SizedBox(width: compact ? 3 : 4),
          ExcludeSemantics(
            child: Text(
              label,
              style: theme.textTheme.bodySmall?.copyWith(
                fontSize: compact ? 11.5 : 12.5,
                fontWeight: liked ? FontWeight.w800 : FontWeight.w600,
                color: liked ? colors.accentInk : colors.muted,
              ),
            ),
          ),
        ],
      ],
    );
    if (onTap == null) {
      return ExcludeSemantics(child: content);
    }
    return KesongPressable(
      key: ValueKey<String>('comment-like-${comment.id}'),
      onTap: onTap,
      haptic: true,
      scale: 0.94,
      semanticLabel: liked ? '取消点赞，$label' : '点赞，$label',
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: compact ? 32 : KesongTouch.minTarget,
          minWidth: compact ? 36 : KesongTouch.minTarget,
        ),
        child: Align(
          alignment: Alignment.centerLeft,
          widthFactor: 1,
          heightFactor: compact ? 1 : null,
          child: content,
        ),
      ),
    );
  }
}

class _CommentDeleteAction extends StatelessWidget {
  const _CommentDeleteAction({
    super.key,
    required this.deleting,
    required this.onTap,
  });

  final bool deleting;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final active = !deleting && onTap != null;
    return KesongPressable(
      onTap: active ? onTap : null,
      haptic: false,
      scale: 0.94,
      semanticLabel: deleting ? '正在删除评论' : '删除评论',
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 28, minWidth: 42),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              if (deleting)
                SizedBox(
                  width: 10,
                  height: 10,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.6,
                    color: colors.muted,
                  ),
                )
              else
                Icon(
                  Icons.delete_outline_rounded,
                  size: 14,
                  color: colors.muted.withValues(alpha: 0.85),
                ),
              const SizedBox(width: 3),
              Text(
                deleting ? '删除中' : '删除',
                style: theme.textTheme.labelSmall?.copyWith(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: colors.muted.withValues(alpha: 0.9),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CommentAvatar extends StatelessWidget {
  const _CommentAvatar({
    required this.nickname,
    required this.avatarUrl,
    required this.size,
  });

  final String nickname;
  final String avatarUrl;
  final double size;

  static const List<List<Color>> _palettes = <List<Color>>[
    <Color>[Color(0xFFD99A82), Color(0xFFE8C08A)],
    <Color>[Color(0xFF8FA6C9), Color(0xFFC3B4DD)],
    <Color>[Color(0xFF8EC0A8), Color(0xFFD1DFB9)],
    <Color>[Color(0xFFDFAE86), Color(0xFFF0D8A6)],
    <Color>[Color(0xFFA6B4D9), Color(0xFFD6C6B4)],
  ];

  @override
  Widget build(BuildContext context) {
    final trimmed = nickname.trim();
    final initial = trimmed.isEmpty
        ? '?'
        : String.fromCharCode(trimmed.runes.first);
    var hash = 0;
    for (final unit in trimmed.codeUnits) {
      hash = (hash * 31 + unit) & 0x7fffffff;
    }
    final palette = _palettes[hash % _palettes.length];
    final fallback = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: palette,
        ),
      ),
      child: Center(
        child: Text(
          initial.toUpperCase(),
          style: TextStyle(
            fontSize: size * 0.38,
            fontWeight: FontWeight.w800,
            color: Colors.white,
            height: 1,
          ),
        ),
      ),
    );
    final colors = KesongColors.of(context);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: colors.surfaceAt(0.9),
          width: size >= 30 ? 1.5 : 1,
        ),
      ),
      child: ClipOval(
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            fallback,
            if (avatarUrl.isNotEmpty)
              Image(
                image: kesongSizedImageProvider(
                  KesongNetworkImageProvider(
                    avatarUrl,
                    headers: kesongImageHeaders(avatarUrl),
                  ),
                  width: size,
                  height: size,
                ),
                width: size,
                height: size,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
          ],
        ),
      ),
    );
  }
}

class _CommentsSkeleton extends StatelessWidget {
  const _CommentsSkeleton();

  @override
  Widget build(BuildContext context) {
    return ListView.separated(
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(
        KesongSpace.xl,
        KesongSpace.lg,
        KesongSpace.xl,
        KesongSpace.lg,
      ),
      itemCount: 5,
      separatorBuilder: (_, _) => const SizedBox(height: KesongSpace.xl),
      itemBuilder: (context, index) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const KesongSkeleton(width: 38, height: 38, shape: BoxShape.circle),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const KesongSkeleton(width: 96, height: 13),
                const SizedBox(height: 10),
                const KesongSkeleton(height: 13),
                const SizedBox(height: 7),
                FractionallySizedBox(
                  widthFactor: index.isEven ? 0.72 : 0.56,
                  alignment: Alignment.centerLeft,
                  child: const KesongSkeleton(height: 13),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CommentsFooter extends StatelessWidget {
  const _CommentsFooter({
    required this.loadingMore,
    required this.error,
    required this.hasMore,
    required this.onRetry,
    required this.onLoadMore,
  });

  final bool loadingMore;
  final String? error;
  final bool hasMore;
  final VoidCallback onRetry;
  final VoidCallback onLoadMore;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    Widget child;
    if (loadingMore) {
      child = Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          SizedBox(
            width: 13,
            height: 13,
            child: CircularProgressIndicator(
              strokeWidth: 1.8,
              color: colors.accent,
            ),
          ),
          const SizedBox(width: 7),
          Text(
            '正在加载更多…',
            style: theme.textTheme.bodySmall?.copyWith(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: colors.muted,
            ),
          ),
        ],
      );
    } else if (error != null) {
      child = KesongPressable(
        key: const ValueKey<String>('comments-load-more-retry'),
        onTap: onRetry,
        haptic: false,
        semanticLabel: '加载更多评论失败，点击重试',
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: KesongTouch.minTarget),
          child: Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(Icons.refresh_rounded, size: 14, color: colors.danger),
                const SizedBox(width: 5),
                Text(
                  '加载失败，点击重试',
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: colors.danger,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    } else if (hasMore) {
      child = KesongPressable(
        key: const ValueKey<String>('comments-load-more'),
        onTap: onLoadMore,
        haptic: false,
        semanticLabel: '加载更多评论',
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: KesongTouch.minTarget),
          child: Center(
            child: Text(
              '上滑加载更多',
              style: theme.textTheme.bodySmall?.copyWith(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: colors.muted,
              ),
            ),
          ),
        ),
      );
    } else {
      child = Text(
        '没有更多评论了',
        style: theme.textTheme.bodySmall?.copyWith(
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
          color: colors.muted,
        ),
      );
    }
    return Container(
      constraints: const BoxConstraints(minHeight: 44),
      alignment: Alignment.center,
      padding: const EdgeInsets.only(top: 8),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: colors.lineSoft)),
      ),
      child: child,
    );
  }
}
