import 'package:ds_player/common/widgets/paged.dart';
import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/player/playback_error.dart';
import 'package:ds_player/services/py_plugin/py_plugin_manager.dart';
import 'package:ds_player/services/site/zone_current_site_store.dart';
import 'package:ds_player/services/t4/t4_client.dart';
import 'package:ds_player/utils/site_zone.dart';
import 'package:get/get.dart';

/// 区域浏览面入参（照 CategoryArgs 范式：页面凭它建控制器）
class ZoneBrowseArgs {
  const ZoneBrowseArgs({required this.zone, required this.initialSite});

  final SiteZone zone;
  final T4Site initialSite;
}

/// 区域面加载失败（已收口为用户可见中文）：toString 直出文案，
/// 基座 reload 的「加载失败：$e」拼接后即最终上屏文本，不露异常原文。
class ZoneBrowseLoadError implements Exception {
  ZoneBrowseLoadError(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 区域浏览面控制器（小说/听书/漫画共用）：一个区域当前源的分类
/// 与分页网格。取数口径照 VodController——home() 一次拿分类＋推荐
/// 打底、分类走 category 分页、换源清 py 繁忙标记、空 home 与异常
/// 同权走启动自愈。与 VodController 的分工：那边是点播全局当前源
/// ＋筛选全家桶；这边当前源按区域独立记账（[ZoneCurrentSiteStore]，
/// 不碰全局当前源），v1 无筛选——分类＋分页即达「切源后分类跟随」。
class ZoneBrowseController extends PagedController<T4Vod> {
  ZoneBrowseController(
    this.args, {
    T4Client Function(T4Site site)? clientFactory,
  })  : _clientFactory = clientFactory,
        siteRx = args.initialSite.obs;

  final ZoneBrowseArgs args;
  final T4Client Function(T4Site site)? _clientFactory;

  final Rx<T4Site> siteRx;
  T4Site get site => siteRx.value;
  T4Client get client => (_clientFactory ?? T4Client.new)(site);

  final classes = <T4Category>[].obs;

  /// 当前 tab 槽位：0=推荐，i>0 = classes[i-1]（与 VodController 同语义）
  final tabIndex = 0.obs;
  String currentTid = '';

  /// 推荐无内容（home 推荐为空但分类可用）时隐藏「推荐」chip
  final recommendHidden = false.obs;

  List<T4Vod> _homeList = const [];
  int _siteSeq = 0;

  @override
  Future<void> loadFirst() => loadSite(args.initialSite);

  /// 切源（区域面内）：记账到区域当前源存储后整面重载——分类、
  /// 推荐、搜索（页面以 controller.site 开源内搜索）全部跟随新源。
  Future<void> switchSite(T4Site next) async {
    if (next.key == site.key) return;
    ZoneCurrentSiteStore.setKey(args.zone, next.key);
    await loadSite(next);
  }

  Future<void> retry() => loadSite(site);

  Future<void> loadSite(T4Site s) async {
    final seq = ++_siteSeq;
    siteRx.value = s;
    // 换源 = 放弃旧源：清 py 引擎繁忙标记（同 VodController 口径，
    // 旧源慢超时打的冷却不该妨碍用户立刻判断新源）
    PyPluginManager.clearBusy();
    tabIndex.value = 0;
    currentTid = '';
    recommendHidden.value = false;
    classes.clear();
    _homeList = const [];
    loading.value = true;
    error.value = '';
    try {
      final res = await client.home();
      if (seq != _siteSeq) return;
      // 空 home（分类 0 且推荐 0 条）与异常同权：多为服务未就绪
      // 窗口，抛给下方自愈/错误态，不把空态固化（同 VodController）
      if (res == null || (res.classes.isEmpty && res.list.isEmpty)) {
        throw StateError('服务未就绪（home 空）');
      }
      classes.assignAll(res.classes);
      _homeList = res.list;
      resetBootHeal();
      await reload();
      if (seq != _siteSeq) return;
      // 推荐无内容兜底：隐藏「推荐」chip 并落第一个分类；推荐拉取
      // 失败（error 非空）不落分类，避免同源同病再等一轮超时
      if (tabIndex.value == 0) {
        recommendHidden.value =
            list.isEmpty && classes.isNotEmpty && error.value.isEmpty;
        if (recommendHidden.value) await switchTab(1);
      }
    } catch (e) {
      if (seq != _siteSeq) return;
      // 启动未就绪类错误静默退避自愈（基座计数器），耗尽落错误态
      if (!bootHealExhausted && isBootTransient(e)) {
        loading.value = true;
        error.value = '';
        await Future<void>.delayed(bootHealDelay());
        if (seq == _siteSeq) await loadSite(s);
        return;
      }
      loading.value = false;
      error.value = siteUserFacingError(e, fallback: '加载失败，请稍后重试');
    }
  }

  Future<void> switchTab(int slot) async {
    if (slot == tabIndex.value) return;
    if (slot < 0 || slot > classes.length) return;
    if (slot == 0 && recommendHidden.value) return;
    tabIndex.value = slot;
    currentTid = slot == 0 ? '' : classes[slot - 1].typeId;
    // 干脆切换：立即清列表，杜绝 B 分类显示 A 数据（同 VodController）
    list.clear();
    scrollResetSignal.value++;
    await reload();
  }

  @override
  Future<PagedResult<T4Vod>> fetchPage(int page) async {
    // 推荐槽：home 打底即全部（无翻页），不发 category 空 tid 请求
    // ——部分源对空 t= 直接 500，会把推荐误报成加载失败
    if (tabIndex.value == 0) {
      if (page == 1) return PagedResult(List.of(_homeList), hasNext: false);
      return const PagedResult([], hasNext: false);
    }
    try {
      final res = await client.category(tid: currentTid, pg: page);
      return PagedResult(
        res.list,
        hasNext: res.hasNext && res.list.isNotEmpty,
      );
    } catch (e) {
      throw ZoneBrowseLoadError(
        siteUserFacingError(e, fallback: '加载失败，请稍后重试'),
      );
    }
  }

  @override
  Object keyOf(T4Vod item) => item.vodId;

  /// chips 列表（推荐隐藏时无首项）与下标映射（同 VodController 口径）
  List<T4Category> get chipTabs => [
        if (!recommendHidden.value)
          const T4Category(typeId: '', name: '推荐'),
        ...classes,
      ];

  int get chipIndex =>
      recommendHidden.value ? tabIndex.value - 1 : tabIndex.value;

  int tabIndexFromChip(int chip) => recommendHidden.value ? chip + 1 : chip;
}
