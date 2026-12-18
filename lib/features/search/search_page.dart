import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/haptics.dart';
import '../../core/widgets/moe_card.dart';
import '../../core/widgets/moe_icon_button.dart';
import '../../core/widgets/moe_logo_mark.dart';
import '../../core/widgets/moe_mascot.dart';
import '../../core/widgets/moe_pill_chip.dart';
import '../../core/widgets/moe_pressable.dart';
import '../../core/widgets/moe_search_field.dart';
import '../../core/widgets/moe_section_header.dart';
import '../../core/widgets/moe_skeleton.dart';
import '../../core/widgets/moe_state_view.dart';
import '../account/account_controller.dart';
import '../account/login_sheet.dart';
import '../library/cache_controller.dart';
import '../library/library_controller.dart';
import '../player/data/aggregate_search.dart';
import '../player/models/track.dart';
import '../player/player_controller.dart';
import '../player/widgets/cover_art.dart';
import '../player/widgets/track_actions_sheet.dart';
import 'search_controller.dart';

const List<String> _kQuickSearches = <String>['稻香', '青花瓷', '晴天'];
const Duration _kDebounce = Duration(milliseconds: 450);

class _SourceChoice {
  const _SourceChoice(this.source, this.label, this.icon);

  final MusicSource? source;
  final String label;
  final IconData icon;
}

const List<_SourceChoice> _kSourceChoices = <_SourceChoice>[
  _SourceChoice(null, '全部', Icons.layers_rounded),
  _SourceChoice(MusicSource.kugou, '酷狗', Icons.graphic_eq_rounded),
  _SourceChoice(MusicSource.qq, 'QQ', Icons.music_note_rounded),
  _SourceChoice(MusicSource.kuwo, '酷我', Icons.audiotrack_rounded),
];

class SearchPage extends ConsumerStatefulWidget {
  const SearchPage({super.key});

  @override
  ConsumerState<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends ConsumerState<SearchPage> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  final ScrollController _scroll = ScrollController();
  Timer? _debounce;

  /// 搜索态：只有点过搜索框或正在看结果时才显示音源筛选、最近搜索与试试搜。
  bool _searchMode = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onTextChanged);
    _focusNode.addListener(_onFocusChanged);
    _scroll.addListener(_onScroll);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.removeListener(_onTextChanged);
    _focusNode.removeListener(_onFocusChanged);
    _controller.dispose();
    _focusNode.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    if (!mounted) return;
    if (_focusNode.hasFocus && !_searchMode) {
      setState(() => _searchMode = true);
    }
  }

  void _cancelSearch() {
    _debounce?.cancel();
    _controller.clear();
    ref.read(searchControllerProvider.notifier).clearQuery();
    _focusNode.unfocus();
    if (_searchMode) setState(() => _searchMode = false);
  }

  void _resetSearch() {
    _debounce?.cancel();
    _controller.clear();
    ref.read(searchControllerProvider.notifier).clearQuery();
    _focusNode.requestFocus();
    if (!_searchMode) setState(() => _searchMode = true);
  }

  void _onTextChanged() {
    final text = _controller.text.trim();
    if (text.isEmpty) {
      _debounce?.cancel();
      ref.read(searchControllerProvider.notifier).clearQuery();
      return;
    }
    // 中文输入法还在拼写（拼音串）时不要提前搜。
    if (_controller.value.composing.isValid) return;
    _debounce?.cancel();
    _debounce = Timer(_kDebounce, () {
      if (!mounted) return;
      final current = _controller.text.trim();
      if (current == text && !_controller.value.composing.isValid) {
        unawaited(_submitWord(text, unfocus: false));
      }
    });
  }

  Future<void> _submitWord(String word, {bool unfocus = true}) {
    _debounce?.cancel();
    if (!_searchMode) setState(() => _searchMode = true);
    if (unfocus) _focusNode.unfocus();
    return ref.read(searchControllerProvider.notifier).submit(word);
  }

  void _onSubmitted(String value) {
    final query = value.trim();
    if (query.isEmpty) return;
    unawaited(_submitWord(query));
  }

  void _useWord(String word) {
    _controller.value = TextEditingValue(
      text: word,
      selection: TextSelection.collapsed(offset: word.length),
    );
    if (!_searchMode) setState(() => _searchMode = true);
    unawaited(_submitWord(word));
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final state = ref.read(searchControllerProvider);
    if (state.phase != SearchPhase.ready ||
        !state.hasMore ||
        state.loadingMore ||
        state.loadMoreError != null) {
      return;
    }
    final position = _scroll.position;
    if (position.pixels >= position.maxScrollExtent - 240) {
      unawaited(ref.read(searchControllerProvider.notifier).loadMore());
    }
  }

  Future<void> _selectSource(MusicSource? source) async {
    final notifier = ref.read(searchControllerProvider.notifier);
    final typed = _controller.text.trim();
    final state = ref.read(searchControllerProvider);
    if (typed.isNotEmpty && typed != state.query) {
      notifier.clearQuery();
      await notifier.setSource(source);
      await _submitWord(typed);
      return;
    }
    await notifier.setSource(source);
    if (state.query.isEmpty && typed.isNotEmpty) {
      await _submitWord(typed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final search = ref.watch(searchControllerProvider);
    final hasPlayer = ref.watch(
      playerControllerProvider.select((state) => state.hasTrack),
    );
    final account = ref.watch(accountControllerProvider);
    return SafeArea(
      bottom: false,
      child: ListView(
        controller: _scroll,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: EdgeInsets.fromLTRB(
          MoeGutter.page,
          _searchMode ? 10 : 14,
          MoeGutter.page,
          hasPlayer ? 214 : 132,
        ),
        children: <Widget>[
          // 搜索态聚焦搜索框：品牌头平滑收起，给最近搜索/试试搜腾出空间。
          AnimatedSize(
            duration: MoeMotion.normal,
            curve: MoeMotion.emphasized,
            alignment: Alignment.topCenter,
            child: _searchMode
                ? const SizedBox(width: double.infinity)
                : Column(
                    children: <Widget>[
                      _SearchHeader(
                        loggedIn: account.isLoggedIn,
                        displayName: account.displayName,
                        onSettings: () => context.push('/settings'),
                      ),
                      const SizedBox(height: 20),
                    ],
                  ),
          ),
          Row(
            children: <Widget>[
              Expanded(
                child: MoeSearchField(
                  controller: _controller,
                  focusNode: _focusNode,
                  onSubmitted: _onSubmitted,
                  onClear: () {
                    _debounce?.cancel();
                    ref.read(searchControllerProvider.notifier).clearQuery();
                  },
                ),
              ),
              if (_searchMode) ...<Widget>[
                const SizedBox(width: 6),
                _SearchCancelButton(onTap: _cancelSearch),
              ],
            ],
          ),
          AnimatedSize(
            duration: MoeMotion.normal,
            curve: MoeMotion.emphasized,
            alignment: Alignment.topCenter,
            child: _searchMode
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      const SizedBox(height: 12),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        clipBehavior: Clip.none,
                        child: Row(
                          children: <Widget>[
                            for (
                              var i = 0;
                              i < _kSourceChoices.length;
                              i++
                            ) ...<Widget>[
                              if (i > 0) const SizedBox(width: MoeSpace.xs),
                              MoePillChip(
                                label: _kSourceChoices[i].label,
                                selected:
                                    search.source == _kSourceChoices[i].source,
                                icon: _kSourceChoices[i].icon,
                                dense: true,
                                onTap: () => unawaited(
                                  _selectSource(_kSourceChoices[i].source),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                    ],
                  )
                : const SizedBox(width: double.infinity),
          ),
          AnimatedSwitcher(
            duration: MoeMotion.normal,
            switchInCurve: MoeMotion.emphasized,
            switchOutCurve: MoeMotion.exit,
            layoutBuilder: (current, previous) => Stack(
              alignment: Alignment.topCenter,
              children: <Widget>[...previous, ?current],
            ),
            transitionBuilder: (child, animation) => FadeTransition(
              opacity: animation,
              child: SlideTransition(
                position: Tween<Offset>(
                  begin: const Offset(0, 0.015),
                  end: Offset.zero,
                ).animate(animation),
                child: child,
              ),
            ),
            child: switch (search.phase) {
              SearchPhase.idle =>
                _searchMode
                    ? _SearchIdle(
                        key: const ValueKey<String>('search-idle'),
                        history: search.history,
                        onHistory: _useWord,
                        onRemoveHistory: (word) => unawaited(
                          ref
                              .read(searchControllerProvider.notifier)
                              .removeHistory(word),
                        ),
                        onClearHistory: () => unawaited(
                          ref
                              .read(searchControllerProvider.notifier)
                              .clearHistory(),
                        ),
                        onQuickSearch: _useWord,
                      )
                    : _HomeDiscovery(
                        key: const ValueKey<String>('home-discovery'),
                        onStartSearch: () {
                          if (!_searchMode) setState(() => _searchMode = true);
                          _focusNode.requestFocus();
                        },
                      ),
              SearchPhase.loading => _ResultsLoading(
                key: ValueKey<String>(
                  'loading-${search.query}-${search.source}',
                ),
                query: search.query,
              ),
              SearchPhase.error => _SearchError(
                key: ValueKey<String>('error-${search.query}-${search.source}'),
                query: search.query,
                source: search.source,
                message: search.error ?? '搜索没成功',
                onRetry: () => unawaited(
                  ref.read(searchControllerProvider.notifier).retry(),
                ),
              ),
              SearchPhase.ready =>
                search.tracks.isEmpty
                    ? _SearchEmpty(
                        key: ValueKey<String>(
                          'empty-${search.query}-${search.source}',
                        ),
                        query: search.query,
                        source: search.source,
                        onReset: _resetSearch,
                      )
                    : _SearchResults(
                        key: ValueKey<String>(
                          'results-${search.query}-${search.source}',
                        ),
                        state: search,
                        onPlay: (index) {
                          MoeHaptics.tap();
                          unawaited(
                            ref
                                .read(playerControllerProvider.notifier)
                                .playTrack(
                                  search.tracks[index],
                                  queue: search.tracks,
                                  index: index,
                                ),
                          );
                          context.push('/player');
                        },
                        onRetry: () => unawaited(
                          ref.read(searchControllerProvider.notifier).retry(),
                        ),
                        onLoadMore: () => unawaited(
                          ref
                              .read(searchControllerProvider.notifier)
                              .loadMore(),
                        ),
                      ),
            },
          ),
        ],
      ),
    );
  }
}

String moeGreetingForHour(int hour) {
  if (hour < 5) return '夜深了';
  if (hour < 11) return '早上好';
  if (hour < 14) return '中午好';
  if (hour < 18) return '下午好';
  return '晚上好';
}

class _SearchHeader extends StatelessWidget {
  const _SearchHeader({
    required this.onSettings,
    required this.loggedIn,
    required this.displayName,
  });

  final VoidCallback onSettings;
  final bool loggedIn;
  final String displayName;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = MoeColors.of(context);
    final jelly = colors.isJelly;
    final greeting = moeGreetingForHour(DateTime.now().hour);
    return Row(
      children: <Widget>[
        const MoeLogoMark(size: 46),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                jelly
                    ? (loggedIn ? '$greeting，$displayName' : '可颂 · 耳朵的小面包房')
                    : '可颂',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: jelly
                    ? theme.textTheme.bodySmall?.copyWith(
                        color: colors.inkSoft,
                        letterSpacing: 0.2,
                      )
                    : theme.textTheme.headlineMedium?.copyWith(
                        fontSize: 24,
                        letterSpacing: 0.6,
                      ),
              ),
              jelly ? const SizedBox(height: 2) : const SizedBox(height: 1),
              Text(
                jelly ? '想听点什么？' : '好歌趁热听',
                style: jelly
                    ? theme.textTheme.headlineMedium?.copyWith(fontSize: 24)
                    : theme.textTheme.bodySmall?.copyWith(
                        color: colors.muted,
                        letterSpacing: 0.4,
                      ),
              ),
            ],
          ),
        ),
        MoeIconButton(
          icon: Icons.tune_rounded,
          tooltip: '设置与外观',
          onTap: onSettings,
        ),
      ],
    );
  }
}

class _SearchCancelButton extends StatelessWidget {
  const _SearchCancelButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = MoeColors.of(context);
    return MoePressable(
      onTap: onTap,
      haptic: false,
      scale: 0.95,
      semanticLabel: '取消搜索',
      child: Container(
        height: 52,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        alignment: Alignment.center,
        child: Text(
          '取消',
          style: theme.textTheme.labelLarge?.copyWith(
            color: colors.accentInk,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

/// 发现首页：不常驻搜索筛选与历史，只保留值得逛的入口。
class _HomeDiscovery extends ConsumerWidget {
  const _HomeDiscovery({super.key, required this.onStartSearch});

  final VoidCallback onStartSearch;

  Future<void> _openGated(
    BuildContext context,
    bool loggedIn,
    String route,
  ) async {
    if (!loggedIn) {
      await showLoginSheet(context);
      return;
    }
    if (context.mounted) context.push(route);
  }

  Future<void> _playRecent(
    BuildContext context,
    WidgetRef ref,
    List<Track> recents,
    int index,
  ) async {
    MoeHaptics.tap();
    unawaited(
      ref
          .read(playerControllerProvider.notifier)
          .playTrack(recents[index], queue: recents, index: index),
    );
    context.push('/player');
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = MoeColors.of(context);
    // watch 确保账号会话在首页就会恢复，点入口时拿到的是已加载的登录态。
    final loggedIn = ref.watch(
      accountControllerProvider.select((s) => s.isLoggedIn),
    );
    final recents = ref.watch(
      libraryControllerProvider.select((s) => s.recents),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const MoeSectionHeader(title: '听点什么', subtitle: '从这里开始，随便听听'),
        const SizedBox(height: MoeSpace.xs),
        Row(
          children: <Widget>[
            Expanded(
              child: SizedBox(
                height: 156,
                child: _DiscoveryCard(
                  title: '每日推荐',
                  subtitle: '每天按口味换一批',
                  icon: Icons.wb_sunny_rounded,
                  start: colors.warmStart,
                  end: colors.warmEnd,
                  iconColor: colors.accentInk,
                  mascot: MoeMascotPose.sun,
                  onTap: () => _openGated(context, loggedIn, '/daily'),
                ),
              ),
            ),
            const SizedBox(width: MoeSpace.sm),
            Expanded(
              child: SizedBox(
                height: 156,
                child: _DiscoveryCard(
                  title: '私人 FM',
                  subtitle: '不知道听什么就听它',
                  icon: Icons.radio_rounded,
                  start: colors.coolStart,
                  end: colors.coolEnd,
                  iconColor: colors.coolInk,
                  mascot: MoeMascotPose.radio,
                  onTap: () => _openGated(context, loggedIn, '/fm'),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: MoeSpace.sm),
        SizedBox(
          height: 82,
          child: _DiscoveryCard(
            horizontal: true,
            title: '账号歌单',
            subtitle: '同步酷狗歌单与我喜欢',
            icon: Icons.queue_music_rounded,
            start: colors.sageStart,
            end: colors.sageEnd,
            iconColor: colors.inkSoft,
            onTap: () => context.go('/library'),
          ),
        ),
        if (recents.isNotEmpty) ...<Widget>[
          const SizedBox(height: 22),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: MoeSectionHeader(
              title: '接着听',
              subtitle: '上次听到这儿',
              actionLabel: '最近播放',
              onAction: () => context.push('/recents'),
            ),
          ),
          const SizedBox(height: MoeSpace.xs),
          SizedBox(
            height: 156,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.zero,
              itemCount: recents.take(6).length,
              separatorBuilder: (_, _) => const SizedBox(width: MoeSpace.sm),
              itemBuilder: (context, index) => _RecentCoverCard(
                track: recents[index],
                index: index,
                onTap: () => _playRecent(context, ref, recents, index),
              ),
            ),
          ),
        ],
        const SizedBox(height: 18),
        Align(
          alignment: Alignment.centerLeft,
          child: MoeMascotTip(
            pose: recents.isEmpty ? MoeMascotPose.search : MoeMascotPose.heart,
            text: recents.isEmpty ? '想听什么就点一下搜索，酥酥帮你找～' : '点一下封面，酥酥帮你放首歌～',
            onTap: recents.isEmpty
                ? onStartSearch
                : () => _playRecent(context, ref, recents, 0),
          ),
        ),
      ],
    );
  }
}

class _RecentCoverCard extends ConsumerWidget {
  const _RecentCoverCard({
    required this.track,
    required this.index,
    required this.onTap,
  });

  final Track track;
  final int index;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colors = MoeColors.of(context);
    final localPath = ref.watch(
      cacheControllerProvider.select(
        (state) => state.entries[track.id]?.coverPath,
      ),
    );
    return SizedBox(
      width: 108,
      child: MoePressable(
        onTap: onTap,
        scale: 0.96,
        semanticLabel: '播放 ${track.title}，${track.artist}',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(MoeRadius.lg),
                boxShadow: <BoxShadow>[
                  BoxShadow(
                    color: colors.shadowSoft,
                    blurRadius: 14,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: MoeCoverArt(
                cover: track.cover,
                localPath: localPath,
                size: 108,
                radius: MoeRadius.lg,
                iconSize: 34,
              ),
            ),
            const SizedBox(height: 7),
            Text(
              track.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 1),
            Text(
              track.artist,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                fontSize: 11,
                color: colors.muted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 搜索态待输入：只显示最近搜索与试试搜，不混入发现内容。
class _SearchIdle extends StatelessWidget {
  const _SearchIdle({
    super.key,
    required this.history,
    required this.onHistory,
    required this.onRemoveHistory,
    required this.onClearHistory,
    required this.onQuickSearch,
  });

  final List<String> history;
  final ValueChanged<String> onHistory;
  final ValueChanged<String> onRemoveHistory;
  final VoidCallback onClearHistory;
  final ValueChanged<String> onQuickSearch;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = MoeColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        MoeSectionHeader(
          title: '最近搜索',
          actionLabel: history.isNotEmpty ? '清空' : null,
          onAction: history.isNotEmpty ? onClearHistory : null,
        ),
        const SizedBox(height: MoeSpace.xs),
        if (history.isEmpty)
          MoeCard(
            padding: const EdgeInsets.symmetric(
              horizontal: MoeSpace.md,
              vertical: 14,
            ),
            child: Row(
              children: <Widget>[
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: colors.surfaceSoft,
                  ),
                  child: Icon(
                    Icons.history_rounded,
                    size: 20,
                    color: colors.inkSoft,
                  ),
                ),
                const SizedBox(width: MoeSpace.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text('还没有搜索记录', style: theme.textTheme.titleSmall),
                      const SizedBox(height: 2),
                      Text(
                        '搜过的歌会留在这里，随时能再听一遍',
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          )
        else
          Wrap(
            spacing: MoeSpace.xs,
            runSpacing: MoeSpace.xs,
            children: <Widget>[
              for (final word in history)
                MoePillChip(
                  label: word,
                  selected: false,
                  icon: Icons.history_rounded,
                  dense: true,
                  onTap: () => onHistory(word),
                  onLongPress: () => onRemoveHistory(word),
                ),
            ],
          ),
        const SizedBox(height: 24),
        Text('试试搜', style: theme.textTheme.titleMedium?.copyWith(fontSize: 15)),
        const SizedBox(height: 10),
        Wrap(
          spacing: MoeSpace.xs,
          runSpacing: MoeSpace.xs,
          children: <Widget>[
            for (final word in _kQuickSearches)
              MoePillChip(
                label: word,
                selected: false,
                icon: Icons.north_west_rounded,
                dense: true,
                onTap: () => onQuickSearch(word),
              ),
          ],
        ),
        const SizedBox(height: 26),
        Center(
          child: Column(
            children: <Widget>[
              const MoeMascot(pose: MoeMascotPose.search, size: 126),
              const SizedBox(height: 4),
              Text(
                '搜点什么，酥酥帮你找',
                style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _DiscoveryCard extends StatelessWidget {
  const _DiscoveryCard({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.start,
    required this.end,
    required this.iconColor,
    required this.onTap,
    this.horizontal = false,
    this.mascot,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final Color start;
  final Color end;
  final Color iconColor;
  final VoidCallback onTap;
  final bool horizontal;
  final MoeMascotPose? mascot;

  Widget _iconBadge(MoeColors colors) {
    return Container(
      width: 38,
      height: 38,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: colors.surfaceAt(0.58),
      ),
      child: Icon(icon, size: 20, color: iconColor),
    );
  }

  Widget _arrowBadge(MoeColors colors) {
    return Container(
      width: 30,
      height: 30,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: colors.surfaceAt(0.5),
      ),
      child: Icon(Icons.arrow_outward_rounded, size: 16, color: colors.inkSoft),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = MoeColors.of(context);
    final gradient = LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: <Color>[start, end],
    );
    return MoePressable(
      onTap: onTap,
      scale: 0.975,
      semanticLabel: '$title，$subtitle',
      child: MoeCard(
        padding: horizontal
            ? const EdgeInsets.symmetric(horizontal: 16, vertical: 12)
            : const EdgeInsets.all(16),
        gradient: gradient,
        border: false,
        clipBehavior: mascot != null ? Clip.antiAlias : Clip.none,
        child: mascot != null && !horizontal
            ? Stack(
                children: <Widget>[
                  Positioned(
                    right: -16,
                    bottom: -26,
                    child: IgnorePointer(
                      child: MoeMascot(pose: mascot!, size: 82),
                    ),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          _iconBadge(colors),
                          const Spacer(),
                          _arrowBadge(colors),
                        ],
                      ),
                      const Spacer(),
                      Padding(
                        // 右侧给探头的酥酥留出位置，副标题不再压到它身上。
                        padding: const EdgeInsets.only(right: 26),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              title,
                              style: theme.textTheme.titleMedium?.copyWith(
                                shadows: <Shadow>[
                                  Shadow(
                                    color: colors.bg.withValues(alpha: 0.85),
                                    blurRadius: 6,
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 2),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(
                                subtitle,
                                maxLines: 1,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: colors.ink,
                                  shadows: <Shadow>[
                                    Shadow(
                                      color: colors.bg.withValues(alpha: 0.9),
                                      blurRadius: 7,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              )
            : horizontal
            ? Row(
                children: <Widget>[
                  _iconBadge(colors),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(title, style: theme.textTheme.titleMedium),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.inkSoft,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  _arrowBadge(colors),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      _iconBadge(colors),
                      const Spacer(),
                      _arrowBadge(colors),
                    ],
                  ),
                  const Spacer(),
                  Text(title, style: theme.textTheme.titleMedium),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.inkSoft,
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

// MARK: - 搜索结果

class _SearchResults extends StatelessWidget {
  const _SearchResults({
    super.key,
    required this.state,
    required this.onPlay,
    required this.onRetry,
    required this.onLoadMore,
  });

  final SearchState state;
  final ValueChanged<int> onPlay;
  final VoidCallback onRetry;
  final VoidCallback onLoadMore;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = MoeColors.of(context);
    final okCount = state.states.where((item) => item.ok).length;
    final sourceText = state.source == null
        ? '$okCount 个源'
        : state.source!.label;
    final failed = state.states.where((item) => !item.ok).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 6),
          child: Row(
            children: <Widget>[
              Icon(Icons.search_rounded, size: 16, color: colors.accentInk),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '“${state.query}” · $sourceText · ${state.total} 首',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: colors.inkSoft,
                  ),
                ),
              ),
              Text(
                '${state.elapsedMs} ms',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colors.muted,
                  fontSize: 10,
                ),
              ),
            ],
          ),
        ),
        if (state.states.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(left: 2, bottom: 10),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: <Widget>[
                for (final item in state.states) _SourceStatusPill(state: item),
              ],
            ),
          ),
        if (failed.isNotEmpty) ...<Widget>[
          _PartialFailureNotice(failed: failed, onRetry: onRetry),
          const SizedBox(height: 10),
        ],
        for (var i = 0; i < state.tracks.length; i++) ...<Widget>[
          _ResultTile(track: state.tracks[i], onTap: () => onPlay(i)),
          if (i < state.tracks.length - 1) const SizedBox(height: 8),
        ],
        const SizedBox(height: 14),
        _ResultsFooter(state: state, onLoadMore: onLoadMore),
      ],
    );
  }
}

class _SourceStatusPill extends StatelessWidget {
  const _SourceStatusPill({required this.state});

  final SourceSearchState state;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = MoeColors.of(context);
    final ok = state.ok;
    final color = ok ? colors.accentInk : colors.muted;
    final text = ok
        ? '${state.source.label} ${state.count}'
        : '${state.source.label} 未响应';
    final tooltip = ok
        ? '${state.source.label} · ${state.count} 条 · ${state.elapsedMs}ms'
        : '${state.source.label} · ${state.error ?? '没搜成'}';
    return Tooltip(
      message: tooltip,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: ok
              ? colors.accentSoft.withValues(alpha: 0.6)
              : colors.surfaceSoft,
          borderRadius: BorderRadius.circular(MoeRadius.pill),
          border: Border.all(
            color: ok ? colors.accent.withValues(alpha: 0.25) : colors.lineSoft,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Container(
              width: 5,
              height: 5,
              decoration: BoxDecoration(shape: BoxShape.circle, color: color),
            ),
            const SizedBox(width: 5),
            Text(
              text,
              style: theme.textTheme.labelSmall?.copyWith(
                fontSize: 10,
                color: color,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PartialFailureNotice extends StatelessWidget {
  const _PartialFailureNotice({required this.failed, required this.onRetry});

  final List<SourceSearchState> failed;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = MoeColors.of(context);
    final names = failed.map((item) => item.source.label).join('、');
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 6, 8),
      decoration: BoxDecoration(
        color: colors.warmStart.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(MoeRadius.md),
        border: Border.all(color: colors.warmEnd.withValues(alpha: 0.25)),
      ),
      child: Row(
        children: <Widget>[
          Icon(Icons.wifi_off_rounded, size: 16, color: colors.accentInk),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '$names 没搜成，先显示其余音源的结果',
              style: theme.textTheme.bodySmall?.copyWith(color: colors.inkSoft),
            ),
          ),
          MoePressable(
            onTap: onRetry,
            semanticLabel: '重试搜索',
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: Text(
                '重试',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: colors.accentInk,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ResultsLoading extends StatelessWidget {
  const _ResultsLoading({super.key, required this.query});

  final String query;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = MoeColors.of(context);
    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 10),
          child: Row(
            children: <Widget>[
              SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  valueColor: AlwaysStoppedAnimation<Color>(colors.accentInk),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '正在搜索“$query”…',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: colors.inkSoft,
                  ),
                ),
              ),
            ],
          ),
        ),
        for (var i = 0; i < 4; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: MoeCard(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
              child: Row(
                children: <Widget>[
                  const MoeSkeleton(
                    width: 52,
                    height: 52,
                    radius: MoeRadius.md,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        MoeSkeleton(width: i.isEven ? 150 : 112, height: 15),
                        const SizedBox(height: 8),
                        MoeSkeleton(width: i.isEven ? 96 : 140, height: 12),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _SearchError extends StatelessWidget {
  const _SearchError({
    super.key,
    required this.query,
    required this.source,
    required this.message,
    required this.onRetry,
  });

  final String query;
  final MusicSource? source;
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final scope = source == null ? '全部音源' : source!.label;
    return MoeCard(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: MoeStateView(
        compact: true,
        icon: Icons.wifi_off_rounded,
        mascot: MoeMascotPose.sad,
        title: '搜索没成功',
        message: '“$query” · $scope\n$message',
        actionLabel: '再试一次',
        actionIcon: Icons.refresh_rounded,
        onAction: onRetry,
      ),
    );
  }
}

class _SearchEmpty extends StatelessWidget {
  const _SearchEmpty({
    super.key,
    required this.query,
    required this.source,
    required this.onReset,
  });

  final String query;
  final MusicSource? source;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    return MoeCard(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: MoeStateView(
        compact: true,
        icon: Icons.search_off_rounded,
        mascot: MoeMascotPose.search,
        title: '没找到“$query”',
        message: source == null
            ? '三个音源都没找到，换个关键词，或者只搜歌名、歌手名。'
            : '${source!.label} 没找到，换个关键词或切到「全部」试试。',
        actionLabel: '换个关键词',
        actionIcon: Icons.refresh_rounded,
        onAction: onReset,
      ),
    );
  }
}

class _ResultTile extends StatelessWidget {
  const _ResultTile({required this.track, required this.onTap});

  final Track track;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = MoeColors.of(context);
    final extraSources = track.alts.length;
    return MoeCard(
      padding: EdgeInsets.zero,
      radius: MoeRadius.lg,
      child: MoePressable(
        onTap: onTap,
        haptic: false,
        semanticLabel: '播放 ${track.title}，${track.artist}',
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          child: Row(
            children: <Widget>[
              Stack(
                children: <Widget>[
                  MoeCoverArt(
                    cover: track.cover,
                    size: 52,
                    radius: MoeRadius.md,
                  ),
                  Positioned(
                    right: 2,
                    bottom: 2,
                    child: Container(
                      width: 20,
                      height: 20,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: colors.surfaceAt(0.88),
                      ),
                      child: Icon(
                        Icons.play_arrow_rounded,
                        size: 15,
                        color: colors.accentInk,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Flexible(
                          child: Text(
                            track.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        if (track.vip) ...<Widget>[
                          const SizedBox(width: 6),
                          const _Tag(label: 'VIP', highlight: true),
                        ],
                        if (track.quality == 'flac') ...<Widget>[
                          const SizedBox(width: 4),
                          const _Tag(label: '无损'),
                        ] else if (track.quality == '320k') ...<Widget>[
                          const SizedBox(width: 4),
                          const _Tag(label: 'HQ'),
                        ],
                        if (extraSources > 0) ...<Widget>[
                          const SizedBox(width: 4),
                          _Tag(label: '+$extraSources 源', highlight: true),
                        ],
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      <String>[
                        track.artist,
                        if ((track.album ?? '').isNotEmpty) track.album!,
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.muted,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  _SourceBadge(source: track.source),
                  const SizedBox(height: 2),
                  TrackMoreButton(track: track),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SourceBadge extends StatelessWidget {
  const _SourceBadge({required this.source});

  final MusicSource source;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final base = switch (source) {
      MusicSource.kugou => const Color(0xFF2F6FD0),
      MusicSource.qq => const Color(0xFF1F9E63),
      MusicSource.kuwo => const Color(0xFFB06000),
    };
    final ink = dark ? Color.lerp(base, Colors.white, 0.45)! : base;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
      decoration: BoxDecoration(
        color: base.withValues(alpha: dark ? 0.22 : 0.1),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        source.label,
        style: theme.textTheme.labelSmall?.copyWith(
          fontSize: 9.5,
          height: 1.2,
          color: ink,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _ResultsFooter extends StatelessWidget {
  const _ResultsFooter({required this.state, required this.onLoadMore});

  final SearchState state;
  final VoidCallback onLoadMore;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = MoeColors.of(context);
    if (state.loadingMore) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                valueColor: AlwaysStoppedAnimation<Color>(colors.accentInk),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '正在加载更多…',
              style: theme.textTheme.labelMedium?.copyWith(color: colors.muted),
            ),
          ],
        ),
      );
    }
    if (state.loadMoreError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            children: <Widget>[
              Text(
                '加载更多没成功：${state.loadMoreError}',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
              ),
              const SizedBox(height: 6),
              MoePillChip(
                label: '重试加载',
                selected: false,
                icon: Icons.refresh_rounded,
                dense: true,
                onTap: onLoadMore,
              ),
            ],
          ),
        ),
      );
    }
    if (state.hasMore) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: MoePillChip(
            label: '加载更多',
            selected: false,
            icon: Icons.expand_more_rounded,
            dense: true,
            onTap: onLoadMore,
          ),
        ),
      );
    }
    if (state.page > 1) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Center(
          child: Text(
            '已经到底啦',
            style: theme.textTheme.labelSmall?.copyWith(color: colors.muted),
          ),
        ),
      );
    }
    return const SizedBox(height: 4);
  }
}

class _Tag extends StatelessWidget {
  const _Tag({required this.label, this.highlight = false});

  final String label;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final colors = MoeColors.of(context);
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
      decoration: BoxDecoration(
        color: highlight ? colors.accentSoft : colors.surfaceSoft,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: highlight
              ? colors.accent.withValues(alpha: 0.4)
              : colors.lineSoft,
        ),
      ),
      child: Text(
        label,
        style: theme.textTheme.labelSmall?.copyWith(
          fontSize: 9.5,
          height: 1.2,
          color: highlight ? colors.accentInk : colors.inkSoft,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}
