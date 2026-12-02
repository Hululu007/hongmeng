/// 助手工具审批分级（原生聊天页审批门的判定单点）。
///
/// 分级表（用户 2026-12-02 定版口径）：
/// | 级 | 内容 | 审批 |
/// |---|---|---|
/// | read 只读 | 查站/读源/读报告/列表类（注册表 readOnly） | 自动放行 |
/// | localWrite 写本地源 | write_source / py_run / dr3_run / 规则写工具 / local_sources_sync | 自动放行 |
/// | write 一般写 | 建站/改设置（非关键项）/装包/沙盒执行等其余控制类 | 跟随会话「自动允许」开关 |
/// | destructive 破坏类 | 注册表 destructive 标记（删站/删源/清回收站/删档案/清历史等）＋ 改关键设置项 | **恒走用户确认**——自动允许开着也要弹卡，且「本对话都允许」不覆盖本级（下次仍弹） |
///
/// 关键设置项 = 改了会动控制面/播放链/全局端点的键（见
/// [agentCriticalSettingKeys]）；其余设置项走一般写级。
library;

/// 审批级
enum AgentToolTier { read, localWrite, write, destructive }

/// 写本地源级工具名（写完即热换生效、可由源文件本身回滚，风险低）
const Set<String> agentLocalWriteTools = {
  'write_source',
  'py_run',
  'dr3_run',
  'hiker_rule_write',
  'legado_rule_write',
  'local_sources_sync',
};

/// settings_set 的关键项（改这些恒确认）
const Set<String> agentCriticalSettingKeys = {
  'mcpControlEnabled', // 助手控制面总开关
  'playerKernel', // 播放核心
  'proxyPlayEnabled', // 代理播放
  'danmakuApiBase', // 弹幕全局端点
  'epgGlobalUrl', // 直播 EPG 全局端点
  'homeBrowserUrl', // 浏览器主页
};

/// 工具分级（纯函数，契约测试直入）。[readOnly]/[destructive] 取注册表
/// 声明（McpToolRegistry.byName）；查无此工具时两旗皆 false → 一般写级
/// （未知工具不自动放行）。
AgentToolTier agentToolTierOf(
  String name, {
  required bool readOnly,
  required bool destructive,
  Map<String, dynamic> args = const {},
}) {
  if (destructive) return AgentToolTier.destructive;
  if (name == 'settings_set' &&
      agentCriticalSettingKeys.contains(args['key']?.toString())) {
    return AgentToolTier.destructive;
  }
  if (readOnly) return AgentToolTier.read;
  if (agentLocalWriteTools.contains(name)) return AgentToolTier.localWrite;
  return AgentToolTier.write;
}

/// 该级在本会话设置下是否需要弹审批卡
bool agentTierNeedsApproval(
  AgentToolTier tier, {
  required bool autoAllowTools,
}) =>
    switch (tier) {
      AgentToolTier.read => false,
      AgentToolTier.localWrite => false,
      AgentToolTier.write => !autoAllowTools,
      AgentToolTier.destructive => true,
    };

/// 审批卡上的分级标注（破坏类明示恒确认，其余级不打扰不标）
String? agentTierLabel(AgentToolTier tier) => switch (tier) {
      AgentToolTier.destructive => '破坏类动作 · 恒需确认',
      _ => null,
    };
