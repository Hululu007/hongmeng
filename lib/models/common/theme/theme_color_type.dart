import 'package:material_ui/material_ui.dart';

/// 主题色定义：color=主色（ColorScheme seed / 单色 UI 用）；gradient 非空
/// 为「渐变系列」主题，品牌强调位（我的页源卡片等）以渐变装饰
typedef ColorTheme = ({Color color, String label, List<Color>? gradient});

const List<ColorTheme> colorThemeTypes = [
  // ===== 纯色 =====
  (color: Color(0xFFE23E2B), label: '影院红', gradient: null),
  (color: Color(0xFF5CB67B), label: '绿色', gradient: null),
  (color: Color(0xFFFF7299), label: '粉红色', gradient: null),
  (color: Colors.red, label: '红色', gradient: null),
  (color: Colors.orange, label: '橙色', gradient: null),
  (color: Colors.amber, label: '琥珀色', gradient: null),
  (color: Colors.teal, label: '青色', gradient: null),
  (color: Colors.cyan, label: '蓝绿色', gradient: null),
  (color: Colors.lightBlue, label: '浅蓝色', gradient: null),
  (color: Colors.blue, label: '蓝色', gradient: null),
  (color: Colors.indigo, label: '靛蓝色', gradient: null),
  (color: Colors.purple, label: '紫色', gradient: null),
  (color: Colors.deepPurple, label: '深紫色', gradient: null),
  (color: Colors.blueGrey, label: '蓝灰色', gradient: null),
  (color: Colors.brown, label: '棕色', gradient: null),
  (color: Colors.grey, label: '灰色', gradient: null),
  // ===== 渐变系列（color 取渐变主色做 seed）=====
  (
    color: Color(0xFFFF512F),
    label: '落日焰火',
    gradient: [Color(0xFFFF512F), Color(0xFFF09819)],
  ),
  (
    color: Color(0xFF7F00FF),
    label: '紫夜霓虹',
    gradient: [Color(0xFF7F00FF), Color(0xFFE100FF)],
  ),
  (
    color: Color(0xFF36D1DC),
    label: '海洋蓝青',
    gradient: [Color(0xFF36D1DC), Color(0xFF5B86E5)],
  ),
  (
    color: Color(0xFF11998E),
    label: '森野晨绿',
    gradient: [Color(0xFF11998E), Color(0xFF38EF7D)],
  ),
  (
    color: Color(0xFFFC466B),
    label: '樱粉流光',
    gradient: [Color(0xFFFC466B), Color(0xFF3F5EFB)],
  ),
  (
    color: Color(0xFFF2994A),
    label: '琥珀黄昏',
    gradient: [Color(0xFFF2994A), Color(0xFFF2C94C)],
  ),
  (
    color: Color(0xFFFF9A9E),
    label: '蜜桃仙境',
    gradient: [Color(0xFFFF9A9E), Color(0xFFFECFEF)],
  ),
  (
    color: Color(0xFF2193B0),
    label: '蔚蓝海岸',
    gradient: [Color(0xFF2193B0), Color(0xFF6DD5FA)],
  ),
  (
    color: Color(0xFFEB3349),
    label: '红枫晚霞',
    gradient: [Color(0xFFEB3349), Color(0xFFF45627)],
  ),
  (
    color: Color(0xFF1E3C72),
    label: '星空深蓝',
    gradient: [Color(0xFF1E3C72), Color(0xFF2A5298)],
  ),
  (
    color: Color(0xFFA18CD1),
    label: '香芋奶紫',
    gradient: [Color(0xFFA18CD1), Color(0xFFFBC2EB)],
  ),
  (
    color: Color(0xFF134E5E),
    label: '青柠苏打',
    gradient: [Color(0xFF134E5E), Color(0xFF71B280)],
  ),
];
