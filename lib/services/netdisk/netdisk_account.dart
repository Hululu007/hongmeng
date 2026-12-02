/// 网盘管理（ds.netdisks）账号模型——服务器型账号（Emby / WebDAV /
/// Alist），与五家 OAuth 云盘（lib/services/drive/）是两套账、互不读
/// 对方凭据。本对象只存非敏感元数据；密码 / 令牌不进本对象，经
/// CloudCredentialStore 混淆存储（见 netdisk_store.dart），对外只出
/// passMasked 投影（桥 list 与管理页共用）。
library;

/// 一个网盘服务器账号（实验室「网盘管理」与配置助手网盘区同源数据）。
class NetdiskAccount {
  NetdiskAccount({
    required this.id,
    required this.name,
    required this.type,
    required this.url,
    this.user = '',
    this.root = '/',
    this.enabled = true,
    this.insecure = true,
    this.timeoutSec = 30,
    this.showAll = false,
  });

  /// 账号 id（`nd<毫秒戳>` 形态，桥与站行 key 据此派生）。
  final String id;

  /// 显示名（添加时留空由桥/页面取 url 域名兜底）。
  String name;

  /// 协议三值：emby / webdav / alist（官方 netdisk.sheet 口径）。
  String type;

  /// 服务器地址（http(s)://host[:port][/base]）。
  String url;

  /// 用户名（Emby 填用户名；WebDAV/Alist 为登录名）。
  String user;

  /// 浏览根路径（WebDAV/Alist 蜘蛛 cfg.root；Emby 不消费），默认 `/`。
  String root;

  /// 启用态：启用才成站（见 netdisk_station_sync.dart）。
  bool enabled;

  /// 是否容忍自签证书（蜘蛛 cfg.insecure，官方蜘蛛缺省 true）。
  bool insecure;

  /// 连接超时秒数（蜘蛛 cfg.timeout，缺省 30）。
  int timeoutSec;

  /// 是否显示全部文件（蜘蛛 cfg.showAll，缺省 false 只显媒体类）。
  bool showAll;

  /// 协议三值全集（桥 add 校验、管理页下拉共用）。
  static const types = ['emby', 'webdav', 'alist'];

  /// 协议显示名。
  static String typeLabel(String type) => switch (type) {
        'emby' => 'Emby',
        'webdav' => 'WebDAV',
        'alist' => 'Alist',
        _ => type,
      };

  /// WebDAV 无搜索（蜘蛛 searchable=0 坐实）；Emby/Alist 可搜索。
  bool get searchable => type != 'webdav';

  /// 元数据落盘形态（不含密码/令牌——凭据只写不读，见 store）。
  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'type': type,
        'url': url,
        'user': user,
        'root': root,
        'enabled': enabled,
        'insecure': insecure,
        'timeoutSec': timeoutSec,
        'showAll': showAll,
      };

  factory NetdiskAccount.fromJson(Map<String, dynamic> json) {
    final type = json['type']?.toString() ?? 'webdav';
    return NetdiskAccount(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      type: types.contains(type) ? type : 'webdav',
      url: json['url']?.toString() ?? '',
      user: json['user']?.toString() ?? '',
      root: (json['root']?.toString().isNotEmpty ?? false)
          ? json['root'].toString()
          : '/',
      enabled: json['enabled'] != false,
      insecure: json['insecure'] != false,
      timeoutSec: (json['timeoutSec'] as num?)?.toInt() ?? 30,
      showAll: json['showAll'] == true,
    );
  }
}

/// 桥 list 条目（纯函数，单测直入）：字段逐字对官方 1.2.7 契约
/// `{id, name, url, enabled, type, user, passMasked}`——密码只回掩码，
/// 无密码回空串（页面以 `a.passMasked || '无密码'` 消费）。
Map<String, dynamic> netdiskEntryOf(NetdiskAccount a,
        {required bool hasPass}) =>
    {
      'id': a.id,
      'name': a.name,
      'url': a.url,
      'enabled': a.enabled,
      'type': a.type,
      'user': a.user,
      'passMasked': hasPass ? '******' : '',
    };

/// 桥 list 载荷组装（纯函数，单测直入）。
Map<String, dynamic> netdisksPayload(
        List<NetdiskAccount> accounts, Set<String> passIds) =>
    {
      'list': [
        for (final a in accounts)
          netdiskEntryOf(a, hasPass: passIds.contains(a.id)),
      ],
    };

/// 成站 ext 配置（纯函数，单测直入）：字段逐字对官方 nd_spider.py
/// `_make_client` 的 cfg 读法——ndType/url/user/pass/token/root 为
/// 账号面字段，insecure/timeout/showAll 为高级项（蜘蛛缺省同此）。
Map<String, dynamic> netdiskCfgOf(
  NetdiskAccount a, {
  required String pass,
  required String token,
}) =>
    {
      'ndType': a.type,
      'url': a.url,
      'user': a.user,
      'pass': pass,
      'token': token,
      'root': a.root,
      'insecure': a.insecure,
      'timeout': a.timeoutSec,
      'showAll': a.showAll,
    };
