/// 起始页（2026-10-22 三次迭代）：上半区海报卡（内置壁纸随机 / 必应
/// 每日在线，空态全宽 16:9、非空 21:9，名言叠下沿渐变）+ 居中搜索框 +
/// 最近访问 + 书签宫格 + 底部快捷行。
///
/// 搜索框是「假框 → 点击激活真框」两态：默认不驻留焦点，根治「点
/// 书签/历史/设置返回后焦点恢复到输入框自动弹 IME」（路由 pop 焦点
/// 恢复找不到节点即不恢复）。
///
/// 网络：除海报模式 = 必应在线（仅取每日壁纸一张，失败回落内置）外，
/// 本文件零网络请求（BrowserIconTile 默认 allowNetworkImage=false）。
library;

import 'package:ds_player/common/density.dart';
import 'package:ds_player/pages/browser/browser_controller.dart';
import 'package:ds_player/pages/browser/widgets/common/browser_icon_tile.dart';
import 'package:ds_player/services/browser/browser_bookmarks.dart';
import 'package:ds_player/services/browser/browser_history.dart';
import 'package:ds_player/services/browser/browser_limits.dart';
import 'package:ds_player/services/browser/browser_poster.dart';
import 'package:ds_player/services/browser/browser_quotes.dart';
import 'package:ds_player/services/browser/browser_url.dart';
import 'package:ds_player/services/browser_prefs.dart';
import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

/// 起始页「海报以外」固定区的高度预算：上下间距（12/14~20）+ 搜索框
/// （假框 46 / 真框 48）+ 底部快捷行（~50）+ 列表最小可视高（~40）+ 余量。
/// 海报按 `视口高 - 本预算` 裁高，保证任意视口（IME 压矮/横屏）下整列不溢出。
const double _kStartFixedReserve = 190;

class BrowserStartPage extends StatefulWidget {
  const BrowserStartPage({
    super.key,
    required this.controller,
    required this.onOpenUrl,
    required this.onOpenBookmarks,
    required this.onOpenHistory,
    required this.onOpenDownloads,
    required this.onOpenSettings,
  });

  final BrowserController controller;
  final ValueChanged<String> onOpenUrl;
  final VoidCallback onOpenBookmarks;
  final VoidCallback onOpenHistory;
  final VoidCallback onOpenDownloads;
  final VoidCallback onOpenSettings;

  @override
  State<BrowserStartPage> createState() => _BrowserStartPageState();
}

class _BrowserStartPageState extends State<BrowserStartPage> {
  /// 名言与内置海报都可被长按重抽（可变）；初始挂载时各随机一次
  String _quote = browserRandomQuote();
  String _builtinPoster = randomBuiltinPoster();

  /// 必应在线壁纸（posterOnline 时异步取；未就绪/失败显示内置回落）
  BingPoster? _bing;

  /// 长按海报换一张：**图 + 名言一起换**。内置随机重抽（避开当前
  /// 张/当前条）；必应模式弃缓存重拉一张不同日期的（失败保持旧图，
  /// 名言照换）
  void _shufflePoster() {
    var quote = _quote;
    while (quote == _quote) {
      quote = browserRandomQuote();
    }
    final nextQuote = quote;
    if (BrowserPrefs.posterOnline) {
      fetchBingPoster(refresh: true).then((p) {
        if (mounted && p != null) setState(() => _bing = p);
      });
      setState(() => _quote = nextQuote);
      return;
    }
    String next = _builtinPoster;
    while (next == _builtinPoster) {
      next = randomBuiltinPoster();
    }
    setState(() {
      _builtinPoster = next;
      _quote = nextQuote;
    });
  }

  @override
  void initState() {
    super.initState();
    if (BrowserPrefs.posterOnline) {
      fetchBingPoster().then((p) {
        if (mounted && p != null) setState(() => _bing = p);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ColoredBox(
      color: cs.surface,
      // 矮视口海报让位：整列上半的固定区（海报 + 搜索框 + 快捷行）在视口被
      // IME 压矮后会整体溢出（2026-11-04 真机 RenderFlex 21px 实锤——
      // adjustResize 缩小窗口，而壳 Scaffold 不消费 viewInsets）。海报是
      // 装饰件，按剩余高度裁高；剩余不足 60 直接不挂载。
      child: LayoutBuilder(builder: (context, cons) {
        final posterMax = cons.maxHeight - _kStartFixedReserve;
        return Obx(() {
          // 同步段读两个列表与引擎 revision，注册依赖
          widget.controller.engineRevision.value;
          final history = recentBrowserHistory(
            widget.controller.history.toList(),
            limit: BrowserLimits.startRecent,
          );
          final bookmarks = widget.controller.bookmarks
              .take(BrowserLimits.startBookmarks)
              .toList();
          final empty = history.isEmpty && bookmarks.isEmpty;
          // 空态：海报 3:2（主流海报比例，主体感足）在上 1/4、搜索框垂直
          // 居中（上下弹性别 30:30）；有内容：海报贴顶 16:9 紧凑
          return Column(
            children: [
              if (empty)
                const Expanded(flex: 30, child: SizedBox.expand())
              else
                const SizedBox(height: 12),
              if (posterMax >= 60)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: _posterCard(empty ? 3 / 2 : 16 / 9, posterMax),
                ),
              SizedBox(height: empty ? 20 : 14),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: _StartSearchField(controller: widget.controller),
              ),
              if (empty)
                const Expanded(flex: 30, child: SizedBox.expand())
              else
                Expanded(
                  flex: 26,
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
                    children: [
                      if (history.isNotEmpty) ...[
                        _sectionTitle(cs, '最近访问'),
                        Wrap(
                          spacing: Ds.sp4,
                          runSpacing: Ds.sp4,
                          children: [
                            for (final e in history)
                              _HistoryChip(
                                entry: e,
                                onTap: () => widget.onOpenUrl(e.url),
                              ),
                          ],
                        ),
                        const SizedBox(height: Ds.sp6),
                      ],
                      if (bookmarks.isNotEmpty) ...[
                        _sectionTitle(cs, '书签'),
                        Wrap(
                          spacing: Ds.sp4,
                          runSpacing: Ds.sp4,
                          children: [
                            for (final b in bookmarks)
                              _BookmarkTile(
                                bookmark: b,
                                onTap: () => widget.onOpenUrl(b.url),
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: _quickRow(context, cs),
              ),
            ],
          );
        });
      }),
    );
  }

  /// 海报卡：壁纸（bing 在线优先、内置随机回落）+ 底部渐变 + 名言白字
  /// （渐变保证任意壁纸下可读）；bing 模式右下角带版权图注小字。
  /// **长按换一张**（内置重抽 / 必应重拉不同日期，主流壁纸交互）。
  /// [maxHeight] 为视口算出的高度上限：宽度定死后按比例算高，超过上限
  /// 则压高（图 cover 裁切），保证矮视口下整列不溢出。
  Widget _posterCard(double aspectRatio, double maxHeight) {
    final online = BrowserPrefs.posterOnline && _bing != null;
    return GestureDetector(
      onLongPress: _shufflePoster,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(Ds.r4),
        child: LayoutBuilder(builder: (context, cons) {
          final height = (cons.maxWidth / aspectRatio).clamp(0.0, maxHeight);
          return SizedBox(
            width: double.infinity,
            height: height,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (online)
                  Image.network(
                    _bing!.imageUrl,
                    fit: BoxFit.cover,
                    // 加载失败回落内置（不留灰块）
                    errorBuilder: (_, _, _) => Image.asset(
                      _builtinPoster,
                      fit: BoxFit.cover,
                    ),
                  )
                else
                  Image.asset(_builtinPoster, fit: BoxFit.cover),
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Colors.transparent, Colors.black54],
                      stops: [0.4, 1],
                    ),
                  ),
                ),
                Positioned(
                  left: 16,
                  right: 16,
                  bottom: online ? 18 : 12,
                  child: Text(
                    _quote,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: Ds.fsBody,
                      height: 1.6,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                if (online)
                  Positioned(
                    right: 10,
                    bottom: 4,
                    child: Text(
                      _bing!.copyright,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 10,
                      ),
                    ),
                  ),
              ],
            ),
          );
        }),
      ),
    );
  }

  Widget _sectionTitle(ColorScheme cs, String text) => Padding(
        padding: const EdgeInsets.only(bottom: Ds.sp3),
        child: Text(
          text,
          style: TextStyle(
            fontSize: Ds.fsCaption,
            fontWeight: FontWeight.w600,
            color: cs.onSurfaceVariant,
          ),
        ),
      );

  Widget _quickRow(BuildContext context, ColorScheme cs) {
    return Row(
      children: [
        _quick(context, Icons.star_outline, '书签', widget.onOpenBookmarks),
        const SizedBox(width: Ds.sp4),
        _quick(context, Icons.history, '历史', widget.onOpenHistory),
        const SizedBox(width: Ds.sp4),
        _quick(context, Icons.download_outlined, '下载', widget.onOpenDownloads),
        const SizedBox(width: Ds.sp4),
        _quick(context, Icons.settings_outlined, '设置', widget.onOpenSettings),
      ],
    );
  }

  Widget _quick(
    BuildContext context,
    IconData icon,
    String label,
    VoidCallback onTap,
  ) =>
      Expanded(
        child: Material(
          color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.04),
          borderRadius: BorderRadius.circular(Ds.r3),
          child: InkWell(
            borderRadius: BorderRadius.circular(Ds.r3),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: Ds.sp4),
              child: Column(
                children: [
                  Icon(icon, size: Ds.ic3),
                  const SizedBox(height: Ds.sp1),
                  Text(label, style: const TextStyle(fontSize: Ds.fsBadge)),
                ],
              ),
            ),
          ),
        ),
      );
}

/// 起始页搜索框：默认假框（不驻留焦点），点击激活真框就地输入；失焦
/// 自动退回假框——弹层/路由 pop 的焦点恢复找不到节点，IME 不再乱弹。
/// 提交走 [BrowserController.submitAddress]（与地址栏同一条 URL/关键词
/// 判定链），成功后清空退假框（起始页随 url 变化自然切走）。
class _StartSearchField extends StatefulWidget {
  const _StartSearchField({required this.controller});

  final BrowserController controller;

  @override
  State<_StartSearchField> createState() => _StartSearchFieldState();
}

class _StartSearchFieldState extends State<_StartSearchField> {
  final TextEditingController _text = TextEditingController();
  final FocusNode _focus = FocusNode(debugLabel: 'homeweb.start.search');

  /// 输入激活态：true = 真框（可焦），false = 假框（无焦点节点）
  bool _active = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocusChanged);
    // 语义 id：自动化点「居中搜索框」必须走这里（坐标盲点是铁律禁区）
    UiActions.bindScope('homeweb_start', {
      'homeweb.start.search': _activate,
    });
  }

  @override
  void dispose() {
    UiActions.unbindOwner('homeweb_start');
    _focus.dispose();
    _text.dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    // 失焦即退假框：点快捷行/弹层抢走焦点时，把可焦的 TextField 摘出
    // 树——路由返回的焦点恢复机制找不到原节点就不会恢复，IME 不弹
    if (_active && !_focus.hasFocus && mounted) {
      setState(() => _active = false);
    }
  }

  void _activate() {
    // 真框用 autofocus 在挂载时自取焦点（见 build）；不要在这里
    // requestFocus——节点此刻尚未挂载，若当帧已有 pending 帧，
    // addPostFrameCallback 会早于重建帧执行，焦点请求被静默丢弃
    // （2026-11-04 真机：自动化 tap 只出 toast、不弹 IME）
    setState(() => _active = true);
  }

  void _submit() {
    final raw = _text.text;
    if (raw.trim().isEmpty) return;
    final error = widget.controller.submitAddress(raw);
    if (error != null) {
      SmartDialog.showToast(error);
      return;
    }
    _focus.unfocus(); // → _onFocusChanged 自动退假框
    _text.clear();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    // 引擎切换时外层起始页 Obx 重建本组件，hint 随之刷新
    final hint = '${BrowserPrefs.engine.name}搜索或输入网址';
    if (!_active) {
      return Material(
        color: cs.onSurface.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(Ds.r4),
        child: InkWell(
          borderRadius: BorderRadius.circular(Ds.r4),
          onTap: _activate,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
            child: Row(
              children: [
                Icon(Icons.search, size: Ds.ic4, color: cs.primary),
                const SizedBox(width: Ds.sp5),
                Expanded(
                  child: Text(
                    hint,
                    style: TextStyle(fontSize: Ds.fsTitle, color: cs.outline),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return Material(
      color: cs.onSurface.withValues(alpha: 0.05),
      borderRadius: BorderRadius.circular(Ds.r4),
      clipBehavior: Clip.antiAlias,
      child: TextField(
        controller: _text,
        focusNode: _focus,
        // 仅在激活态挂载 → 挂载即取焦弹 IME；失焦即整框卸载，路由返回
        // 不存在「焦点恢复到输入框自动弹 IME」的路径（两态设计的一半）
        autofocus: true,
        keyboardType: TextInputType.url,
        textInputAction: TextInputAction.go,
        onSubmitted: (_) => _submit(),
        style: const TextStyle(fontSize: Ds.fsBody),
        decoration: InputDecoration(
          isDense: true,
          hintText: hint,
          hintStyle: const TextStyle(fontSize: Ds.fsBody),
          prefixIcon: Icon(Icons.search, size: Ds.ic4, color: cs.primary),
          border: InputBorder.none,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 6, vertical: 12),
        ),
      ),
    );
  }
}

class _HistoryChip extends StatelessWidget {
  const _HistoryChip({required this.entry, required this.onTap});

  final BrowserHistoryEntry entry;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.onSurface.withValues(alpha: 0.04),
      borderRadius: BorderRadius.circular(Ds.r3),
      child: InkWell(
        borderRadius: BorderRadius.circular(Ds.r3),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 220),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: Ds.sp5, vertical: Ds.sp4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                BrowserIconTile(
                  // 空标题用 host 首字母（'?' 块毫无辨识度）
                  title: entry.title.trim().isEmpty
                      ? browserHostOf(entry.url)
                      : entry.title,
                  url: entry.url,
                  size: 20,
                ),
                const SizedBox(width: Ds.sp3),
                Flexible(
                  child: Text(
                    entry.title.trim().isEmpty ? entry.url : entry.title,
                    style: const TextStyle(fontSize: Ds.fsCaption),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _BookmarkTile extends StatelessWidget {
  const _BookmarkTile({required this.bookmark, required this.onTap});

  final BrowserBookmark bookmark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SizedBox(
      width: 82,
      child: Material(
        color: cs.onSurface.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(Ds.r3),
        child: InkWell(
          borderRadius: BorderRadius.circular(Ds.r3),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: Ds.sp4, horizontal: Ds.sp3),
            child: Column(
              children: [
                BrowserIconTile(
                  title: bookmark.displayTitle,
                  url: bookmark.url,
                  size: 30,
                  highlighted: true,
                ),
                const SizedBox(height: Ds.sp2),
                Text(
                  bookmark.displayTitle,
                  style: const TextStyle(fontSize: Ds.fsBadge),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
