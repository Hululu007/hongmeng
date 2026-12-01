import 'package:ds_player/utils/file_icon.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('fileIcon 扩展名映射（DrPlayer fileTypeUtils.js 全表移植）', () {
    test('各组代表扩展名命中组图标', () {
      expect(fileIcon('a.doc'), Icons.description);
      expect(fileIcon('a.xlsx'), Icons.table_chart);
      expect(fileIcon('a.pdf'), Icons.picture_as_pdf);
      expect(fileIcon('readme.txt'), Icons.article);
      expect(fileIcon('photo.JPG'), Icons.image);
      expect(fileIcon('movie.mp4'), Icons.movie);
      expect(fileIcon('song.flac'), Icons.audiotrack);
      expect(fileIcon('pack.zip'), Icons.folder_zip);
      expect(fileIcon('setup.exe'), Icons.terminal);
      expect(fileIcon('index.js'), Icons.code);
      expect(fileIcon('design.psd'), Icons.brush);
      expect(fileIcon('plan.dwg'), Icons.architecture);
      expect(fileIcon('anim.swf'), Icons.flash_on);
      expect(fileIcon('system.iso'), Icons.album);
      expect(fileIcon('linux.torrent'), Icons.rss_feed);
      expect(fileIcon('note.gdoc'), Icons.cloud);
    });

    test('未知扩展名 / 无扩展名 / 空名走兜底', () {
      expect(fileIcon('file.xyz123'), kFallbackFileIcon);
      expect(fileIcon('noext'), kFallbackFileIcon);
      expect(fileIcon('trailing.'), kFallbackFileIcon);
      expect(fileIcon(''), kFallbackFileIcon);
    });

    test('大小写归一', () {
      expect(fileIcon('MOVIE.MP4'), Icons.movie);
      expect(fileIcon('Pic.WeBP'), Icons.image);
    });

    test('路径样名字取末段扩展名（点在文件名中部不误判）', () {
      // 末段扩展名优先：'2024.09.01.mkv' → mkv
      expect(fileIcon('2024.09.01.mkv'), Icons.movie);
    });
  });
}
