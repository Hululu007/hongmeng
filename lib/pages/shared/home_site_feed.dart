import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/services/t4/t4_client.dart';
import 'package:get/get.dart';

/// 首页源 home 接口 TTL 快照（AUDIT §N2/M17 附带）：home/vod/search 三处
/// 各自调 `client.home()` 的收敛点——同一首页源在 TTL 内复用快照，
/// 首页冷启动与搜索页热搜不再重复打 home 接口。
///
/// 快照按源 key 键控：首页源切换（含跟随模式下点播换源）自然失效；
/// [force]=true 绕过 TTL（源切换后的强制重拉）。
/// home() 的返回形状（T4Client.home 的 record 类型别名）
typedef HomeResult = ({
  List<T4Category> classes,
  Map<String, List<T4FilterGroup>> filters,
  List<T4Vod> list,
});

class HomeSiteFeed {
  static final HomeSiteFeed instance = HomeSiteFeed._();

  HomeSiteFeed._();

  static const _ttl = Duration(minutes: 5);

  String? _key;
  HomeResult? _snapshot;
  DateTime _fetchedAt = DateTime.fromMillisecondsSinceEpoch(0);
  Future<HomeResult?>? _inFlight;
  String? _inFlightKey;

  /// 取首页源内容快照：TTL 内命中缓存；**同源且非 force** 的并发合并为
  /// 一次请求（单飞）。跨源或 force 一律新发——否则换源 B 的强制重拉会被
  /// 旧源 A 的在途 Future 吞掉：拿到 A 的数据（新源名+旧内容）或 A 失败
  /// 的 null（空态），且空态自愈 reload 再次吞在途 → 空态固化（荣耀真机
  /// 「首页换源动不动出不来分类/列表」实锤 2026-09-26）。
  Future<HomeResult?> snapshot(T4Site site, {bool force = false}) {
    if (!force &&
        _key == site.key &&
        _snapshot != null &&
        DateTime.now().difference(_fetchedAt) < _ttl) {
      return Future.value(_snapshot);
    }
    final inflight = _inFlight;
    if (inflight != null && _inFlightKey == site.key && !force) {
      return inflight;
    }
    // ignore: unnecessary_nullable_for_local_variable
    Future<HomeResult?>? f;
    f = _fetch(site).whenComplete(() {
      // 仅当在途槽仍是自己才清（被更新请求顶掉时不误清）
      if (identical(_inFlight, f)) {
        _inFlight = null;
        _inFlightKey = null;
      }
    });
    _inFlightKey = site.key;
    _inFlight = f;
    return f;
  }

  Future<HomeResult?> _fetch(T4Site site) async {
    final res = await T4Client(site).home();
    // 请求期间首页源切走：过期结果不落快照（调用方拿到也按 key 丢弃）
    _key = site.key;
    _snapshot = res;
    _fetchedAt = DateTime.now();
    return res;
  }

  /// 首页源变更（或插件重载等）后主动失效
  void invalidate() {
    _key = null;
    _snapshot = null;
  }

  /// 首页源 ever 监听统一（原 home/search 控制器各写一遍，AUDIT §N2）：
  /// 首页源 key 变化，或（跟随模式）点播换源且未单独配置首页源时触发
  void listen(void Function() onChanged) {
    ever<String?>(SiteController.to.homeSiteKey, (_) => onChanged());
    ever<T4Site?>(SiteController.to.current, (_) {
      if ((SiteController.to.homeSiteKey.value ?? '').isEmpty) onChanged();
    });
  }
}
