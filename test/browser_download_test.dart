// 首页浏览器 L0：下载文件名/大小格式化/记录上限。
import 'package:ds_player/services/browser/browser_download.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('大小格式化', () {
    expect(formatBrowserBytes(0), '未知大小');
    expect(formatBrowserBytes(-1), '未知大小');
    expect(formatBrowserBytes(512), '512 B');
    expect(formatBrowserBytes(2048), '2.0 KB');
    expect(formatBrowserBytes(5 * 1024 * 1024), '5.0 MB');
  });

  test('Content-Disposition 文件名（RFC 5987 与普通）', () {
    expect(
      fileNameFromContentDisposition(
        "attachment; filename*=UTF-8''%E4%B8%AD%E6%96%87.pdf",
      ),
      '中文.pdf',
    );
    expect(
      fileNameFromContentDisposition('attachment; filename="a b.zip"'),
      'a b.zip',
    );
    expect(fileNameFromContentDisposition(null), isNull);
    expect(fileNameFromContentDisposition(''), isNull);
  });

  test('文件名回落顺序：建议名 → CD → URL 末段 → download', () {
    expect(
      browserDownloadFileName(
        suggested: 'a.bin',
        contentDisposition: 'filename="b.bin"',
        url: 'https://x.com/c.bin',
      ),
      'a.bin',
    );
    expect(
      browserDownloadFileName(
        contentDisposition: 'filename="b.bin"',
        url: 'https://x.com/c.bin',
      ),
      'b.bin',
    );
    expect(
      browserDownloadFileName(url: 'https://x.com/dir/c.bin?x=1'),
      'c.bin',
    );
    expect(browserDownloadFileName(url: 'https://x.com/'), 'download');
  });

  test('非法字符清洗与长度上限', () {
    expect(sanitizeBrowserFileName('a/b:c*d?.txt'), 'a_b_c_d_.txt');
    expect(sanitizeBrowserFileName('   '), 'download');
    expect(sanitizeBrowserFileName('x' * 300).length, 120);
  });

  test('全点文件名兜底（防目录逃逸）', () {
    expect(sanitizeBrowserFileName('.'), 'download');
    expect(sanitizeBrowserFileName('..'), 'download');
    expect(sanitizeBrowserFileName('...'), 'download');
    expect(sanitizeBrowserFileName('.hidden'), '.hidden');
    expect(browserDownloadFileName(suggested: '..', url: 'https://x.com/a'),
        'download');
  });

  test('记录置顶与上限', () {
    var list = <BrowserDownloadRecord>[];
    for (var i = 0; i < 4; i++) {
      list = recordBrowserDownload(
        list,
        url: 'https://a$i.com/f',
        fileName: 'f$i',
        limit: 2,
      );
    }
    expect(list.length, 2);
    expect(list.first.fileName, 'f3');
    expect(recordBrowserDownload(list, url: '', fileName: 'x'), list);
  });
}
