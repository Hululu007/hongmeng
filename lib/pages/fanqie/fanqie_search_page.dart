/// 番茄搜索页（多源合映一期，DS 风格新写）：调 ApiClient.searchTabs
/// 分组呈现（小说/短剧/漫剧/漫画/听书/视频），空查询时给热门搜索，
/// 输入时给搜索建议。结果点击分发与首页同口径（fanqie_open）。
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../common/widgets/clearable_text_field.dart';
import '../../models/fanqie/media_item.dart';
import '../../models/fanqie/search_discovery.dart';
import '../../services/fanqie/api_client.dart';
import '../../services/fanqie/user_facing_error.dart';
import 'fanqie_open.dart';
import 'widgets/home_design.dart';
import 'widgets/home_moyi_card.dart';
import 'widgets/home_shelf.dart';

class FanqieSearchPage extends StatefulWidget {
  const FanqieSearchPage({super.key, this.initialQuery = ''});

  /// 初始搜索词（分类页瓦片点按带入：凡人分类页老行为——图书
  /// 频道瓦片进图书搜索）；非空时进页即提交一次搜索。
  final String initialQuery;

  @override
  State<FanqieSearchPage> createState() => _FanqieSearchPageState();
}

class _FanqieSearchPageState extends State<FanqieSearchPage> {
  final TextEditingController _controller = TextEditingController();
  List<SearchTab> _tabs = const [];
  List<SearchSuggestion> _suggestions = const [];
  List<HotSearchEntry> _hot = const [];
  bool _loading = false;
  String? _error;
  String _submitted = '';
  Timer? _debounce;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_loadHot());
    final q = widget.initialQuery.trim();
    if (q.isNotEmpty) {
      _controller.text = q;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_search(q));
      });
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _loadHot() async {
    try {
      final hot = await ApiClient.instance.hotSearch();
      if (!mounted) return;
      setState(() => _hot = hot.entries);
    } catch (_) {
      // 热门搜索拉不到不挡搜索本体，静默即可。
    }
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    final query = value.trim();
    if (query.isEmpty || query == _submitted) {
      setState(() => _suggestions = const []);
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 300), () async {
      final gen = ++_generation;
      try {
        final list = await ApiClient.instance.searchSuggestions(query);
        if (!mounted || gen != _generation) return;
        setState(() => _suggestions = list);
      } catch (_) {
        // 建议失败静默：提交搜索仍可用。
      }
    });
  }

  Future<void> _search(String raw) async {
    final query = raw.trim();
    if (query.isEmpty) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _submitted = query;
      _suggestions = const [];
      _loading = true;
      _error = null;
    });
    try {
      final tabs = await ApiClient.instance.searchTabs(query);
      if (!mounted) return;
      setState(() {
        _tabs = tabs;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = userFacingError(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = HomePalette.of(context);
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: FanqiePageBackground(
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
                child: Row(
                  children: [
                    IconButton(
                      icon: const Icon(Icons.arrow_back),
                      color: palette.ink,
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                    Expanded(
                      child: ClearableTextField(
                        controller: _controller,
                        autofocus: true,
                        decoration: const InputDecoration(
                          hintText: '搜索小说 / 短剧 / 漫画 / 听书',
                          border: InputBorder.none,
                        ),
                        textInputAction: TextInputAction.search,
                        onChanged: _onChanged,
                        onSubmitted: _search,
                      ),
                    ),
                    TextButton(
                      onPressed: () => _search(_controller.text),
                      child: const Text('搜索'),
                    ),
                  ],
                ),
              ),
              Expanded(child: _body(palette)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _body(HomePalette palette) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('搜索失败', style: TextStyle(color: palette.ink, fontSize: 16)),
              const SizedBox(height: 8),
              Text(
                _error!,
                style: TextStyle(color: palette.muted, fontSize: 13),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              OutlinedButton(
                onPressed: () => _search(_submitted),
                child: const Text('重试'),
              ),
            ],
          ),
        ),
      );
    }
    if (_submitted.isEmpty) {
      return _discovery(palette);
    }
    final groups = [
      for (final tab in _tabs)
        if (tab.items.isNotEmpty) tab,
    ];
    if (groups.isEmpty) {
      return Center(
        child: Text(
          '没有找到「$_submitted」相关内容',
          style: TextStyle(color: palette.muted, fontSize: 14),
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 24),
      itemCount: groups.length,
      itemBuilder: (context, index) {
        final tab = groups[index];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            HomeSectionHeader(title: tab.title),
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(
                homeGutter,
                4,
                homeGutter,
                8,
              ),
              gridDelegate:
                  const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 132,
                    mainAxisSpacing: 14,
                    crossAxisSpacing: 12,
                    childAspectRatio: 0.52,
                  ),
              itemCount: tab.items.length,
              itemBuilder: (context, i) {
                final item = tab.items[i];
                return MoyiMediaCard(
                  item: item,
                  onTap: () => openFanqieItem(context, item),
                );
              },
            ),
          ],
        );
      },
    );
  }

  /// 未提交搜索时：建议列表（输入中）或热门搜索（空输入）。
  Widget _discovery(HomePalette palette) {
    if (_suggestions.isNotEmpty) {
      return ListView.builder(
        itemCount: _suggestions.length,
        itemBuilder: (context, index) {
          final s = _suggestions[index];
          return ListTile(
            leading: Icon(Icons.search, color: palette.muted, size: 20),
            title: Text(s.text, style: TextStyle(color: palette.ink)),
            onTap: () {
              _controller.text = s.text;
              unawaited(_search(s.text));
            },
          );
        },
      );
    }
    if (_hot.isEmpty) return const SizedBox.shrink();
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(homeGutter, 8, homeGutter, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '热门搜索',
            style: TextStyle(
              color: palette.ink,
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final entry in _hot)
                ActionChip(
                  label: Text(entry.title),
                  onPressed: () {
                    _controller.text = entry.title;
                    unawaited(_search(entry.title));
                  },
                ),
            ],
          ),
        ],
      ),
    );
  }
}
