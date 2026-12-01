import 'package:material_ui/material_ui.dart';

import 'package:ds_player/services/drive/drive_wall_model.dart';

import 'drive_wall.dart';

/// 媒体墙分段整页：某一段的全部条目以横版卡网格展开
/// （窄屏 2 列、宽屏 3 列），点卡回墙面同一打开口。
class DriveWallSectionPage extends StatelessWidget {
  const DriveWallSectionPage({
    super.key,
    required this.title,
    required this.entries,
    required this.onOpen,
  });

  final String title;
  final List<DriveWallEntry> entries;
  final void Function(DriveWallEntry entry) onOpen;

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.of(context).size.width;
    final crossAxisCount = width >= 700 ? 3 : 2;
    return Scaffold(
      appBar: AppBar(title: Text('$title（${entries.length}）')),
      body: GridView.builder(
        padding: const EdgeInsets.all(16),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: crossAxisCount,
          crossAxisSpacing: 12,
          mainAxisSpacing: 12,
          childAspectRatio: 1.25,
        ),
        itemCount: entries.length,
        itemBuilder: (context, index) {
          final entry = entries[index];
          return DriveWallCard(
            entry: entry,
            onTap: () => onOpen(entry),
            width: double.infinity,
          );
        },
      ),
    );
  }
}
