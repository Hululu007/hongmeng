part of 'pan_scrape_auto_queue.dart';

/// 条目键：与多媒体页 _PanEntry.key 同形（providerId|<网盘>:<文件id>），
/// 刮削缓存双索引才对得上。
String panAutoItemKey(String providerId, String fileId) =>
    '$providerId|${CloudDriveEngine.dramaId(providerId, fileId)}';

/// 条目指纹格式版本前缀（2026-12-04 重刮修复批）：v2 起
/// 指纹只认内容同一性（网盘+文件id＋名＋大小），不再含
/// 修改时间。老格式（无前缀）账目由队列比对时静默迁移
/// （见 pan_scrape_auto_queue 的 offerFiles），不触发重刮。
const String panAutoFingerprintVersion = 'v2';

/// 条目指纹：身份（网盘+文件id）＋内容指纹（名/大小）。
/// 改名不换 id 但刮削钥匙就是文件名，必须进指纹；大小是
/// 内容替换的最可靠信号（网盘换内容必换 id 或变大小）。
/// 修改时间**不进指纹**：它不是内容指纹——139 的时间字段
/// 是三级回退（updatedAt/localUpdatedAt/createdAt，不同列
/// 取可能命中不同级）、阿里的 updated_at 在收藏/移动等元
/// 数据操作后即变，内容没变指纹却翻面，正是「刮好的记录
/// 没被认住、过段时间又重刮」的单条级根子。
String panAutoFingerprint(String providerId, CloudDriveFile file) =>
    '$panAutoFingerprintVersion|$providerId|${file.id}|${file.name}|${file.sizeBytes}';

/// 已办账里的指纹是不是当前格式（v2）。老格式指纹与新
/// 指纹不可比：队列认账时按「已办」处理并改写为新指纹，
/// 不许因格式升级把全库重刮一遍。
bool panAutoFingerprintIsCurrent(String fingerprint) =>
    fingerprint.startsWith('$panAutoFingerprintVersion|');

/// 限流判定（2026-11-30 镜像批件①，火蚁定版口径）：错误
/// 文案含「太频繁」/「429」/「rate limit」/「too many
/// requests」（大小写不敏感）即认限流。队列（整段休息后
/// 重试同一页）与页面（文件夹视图友好文案）共用这一份，
/// 不许各写一份漂移。
bool isScrapeRateLimitError(Object error) {
  final text = error.toString().toLowerCase();
  return text.contains('太频繁') ||
      text.contains('429') ||
      text.contains('rate limit') ||
      text.contains('too many requests');
}

/// 发现轮内部信号：列表请求撞限流——不走普通重试额度，
/// 由 _discover 接住后整段休息、休完重试同一页。
class _ScrapeRateLimited implements Exception {
  const _ScrapeRateLimited();
}

/// 番号夹内按类型直判广告的扩展名（用户原话点名四样）。
const panAutoAdExtensions = {'exe', 'apk', 'html', 'txt'};

/// 目录列取（注入点）：按页取一家网盘一个文件夹的原始文件页。
typedef PanDriveFolderLister =
    Future<({List<CloudDriveFile> files, bool hasMore})> Function(
      String providerId,
      String folderId,
      int page,
    );

/// 广告真移（注入点）：把文件移进同盘根「广告·未识别」夹，
/// 成功回 true；移不动（分享/接口拒绝等）回 false 转虚拟。
typedef PanAdMover =
    Future<bool> Function({required String providerId, required String fileId});

/// 广告回退（注入点）：把文件移回原文件夹 id。
typedef PanAdRestorer =
    Future<bool> Function({
      required String providerId,
      required String fileId,
      required String targetFolderId,
    });

/// 一条待刮任务（落盘续跑的单位）。
class PanAutoJob {
  PanAutoJob({
    required this.providerId,
    required this.fileId,
    required this.name,
    required this.folderId,
    required this.fingerprint,
    required this.isFolder,
    this.folderName = '',
    this.folderPath = '',
    this.attempts = 0,
    this.errorStreak = 0,
    this.waitStreak = 0,
    this.nextAtMs = 0,
    this.forceFirst = false,
    this.ranChain = false,
  });

  final String providerId;
  final String fileId;
  String name;
  String folderId;

  /// 所在夹的名与全路径（发现时带入；整理规划判「已在
  /// 现成女优专辑内」靠夹名、记录位置同步靠路径）。老存
  /// 档缺省空——规划按普通夹处理，安全侧。
  String folderName;
  String folderPath;
  String fingerprint;
  final bool isFolder;

  /// 链真跑过且没刮到的次数（终局判定只认这个数）。
  int attempts;

  /// 链抛错的连续次数（抛错不算走完，只退避、不判终局）。
  int errorStreak;

  /// 被负缓存顶住（链没真跑）的连续次数。
  int waitStreak;

  /// 下次可跑时间（退避）。
  int nextAtMs;

  /// 指纹变（改名/换内容）时首跑强制绕缓存。
  bool forceFirst;

  /// 本任务历史上链是否真跑过（终局处置的附加凭据）。
  bool ranChain;

  String get itemKey => panAutoItemKey(providerId, fileId);

  Map<String, dynamic> toJson() => {
    'p': providerId,
    'f': fileId,
    'n': name,
    'dir': folderId,
    if (folderName.isNotEmpty) 'dn': folderName,
    if (folderPath.isNotEmpty) 'dp': folderPath,
    'fp': fingerprint,
    if (isFolder) 'fo': 1,
    'a': attempts,
    'e': errorStreak,
    'w': waitStreak,
    'next': nextAtMs,
    if (forceFirst) 'ff': 1,
    if (ranChain) 'rc': 1,
  };

  factory PanAutoJob.fromJson(Map<String, dynamic> json) {
    return PanAutoJob(
      providerId: json['p']?.toString() ?? '',
      fileId: json['f']?.toString() ?? '',
      name: json['n']?.toString() ?? '',
      folderId: json['dir']?.toString() ?? '',
      folderName: json['dn']?.toString() ?? '',
      folderPath: json['dp']?.toString() ?? '',
      fingerprint: json['fp']?.toString() ?? '',
      isFolder: json['fo'] == 1,
      attempts: (json['a'] as num?)?.toInt() ?? 0,
      errorStreak: (json['e'] as num?)?.toInt() ?? 0,
      waitStreak: (json['w'] as num?)?.toInt() ?? 0,
      nextAtMs: (json['next'] as num?)?.toInt() ?? 0,
      forceFirst: json['ff'] == 1,
      ranChain: json['rc'] == 1,
    );
  }
}

/// 一条待处置任务（广告移走）：挂刮削队列尾部、低优先。
class PanAutoDisposalJob {
  const PanAutoDisposalJob({
    required this.providerId,
    required this.fileId,
    required this.name,
    required this.fromFolderId,
    required this.reason,
  });

  final String providerId;
  final String fileId;
  final String name;
  final String fromFolderId;

  /// 'unidentified' / 'type'（见 pan_scrape_ad_disposal）。
  final String reason;

  String get itemKey => panAutoItemKey(providerId, fileId);

  Map<String, dynamic> toJson() => {
    'p': providerId,
    'f': fileId,
    'n': name,
    'from': fromFolderId,
    'r': reason,
  };

  factory PanAutoDisposalJob.fromJson(Map<String, dynamic> json) {
    return PanAutoDisposalJob(
      providerId: json['p']?.toString() ?? '',
      fileId: json['f']?.toString() ?? '',
      name: json['n']?.toString() ?? '',
      fromFolderId: json['from']?.toString() ?? '',
      reason: json['r']?.toString() ?? 'unidentified',
    );
  }
}

/// 一条待整理任务（刮成后归入媒体库）：挂刮削＋处置之
/// 后、低优先。规划所需的元数据在入队时从刮削结果带入
/// （番号/标题/女优名单），执行时再按当时位置复算规划。
class PanAutoOrganizeJob {
  const PanAutoOrganizeJob({
    required this.providerId,
    required this.fileId,
    required this.name,
    required this.fromFolderId,
    required this.fromFolderName,
    required this.fromFolderPath,
    required this.code,
    required this.title,
    required this.actresses,
  });

  final String providerId;
  final String fileId;
  final String name;
  final String fromFolderId;
  final String fromFolderName;
  final String fromFolderPath;

  /// 刮削元数据（规划输入）：番号、标题、女优名单（有序，
  /// 第一位＝主女优）。
  final String code;
  final String title;
  final List<String> actresses;

  String get itemKey => panAutoItemKey(providerId, fileId);

  Map<String, dynamic> toJson() => {
    'p': providerId,
    'f': fileId,
    'n': name,
    'from': fromFolderId,
    'dn': fromFolderName,
    'dp': fromFolderPath,
    'code': code,
    't': title,
    'act': actresses,
  };

  factory PanAutoOrganizeJob.fromJson(Map<String, dynamic> json) {
    return PanAutoOrganizeJob(
      providerId: json['p']?.toString() ?? '',
      fileId: json['f']?.toString() ?? '',
      name: json['n']?.toString() ?? '',
      fromFolderId: json['from']?.toString() ?? '',
      fromFolderName: json['dn']?.toString() ?? '',
      fromFolderPath: json['dp']?.toString() ?? '',
      code: json['code']?.toString() ?? '',
      title: json['t']?.toString() ?? '',
      actresses: [
        if (json['act'] is List)
          for (final e in json['act'] as List)
            if (e != null && e.toString().isNotEmpty) e.toString(),
      ],
    );
  }
}

/// 队列持久状态存取（待刮＋待处置＋待整理＋已办指纹账）。
