import 'package:ds_player/utils/source_kind.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('源名后缀预判：[书]/[画]/[漫]/其余视频', () {
    expect(guessSourceKind('阅读助手[书]'), SourceKind.novel);
    expect(guessSourceKind('漫画大全[画]'), SourceKind.comic);
    expect(guessSourceKind('某某漫画[漫]'), SourceKind.comic);
    expect(guessSourceKind('红果果[源]'), SourceKind.video);
    expect(guessSourceKind(''), SourceKind.video);
  });
}
