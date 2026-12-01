import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/services/drive/pan_scrape_identify.dart';

void main() {
group('panIdentify 分型（火蚁补型＋19:29 口径）', () {
test('有码番号 → coded', () {
final id = panIdentify('SSIS-123.mp4');
expect(id.kind, PanScrapeKind.coded);
expect(id.code, 'SSIS-123');
expect(id.stableKey, 'code:SSIS-123');
});

test('FC2 → fc2', () {
final id = panIdentify('FC2-PPV-1234567.mp4');
expect(id.kind, PanScrapeKind.fc2);
});

test('连写 cid → cid', () {
final id = panIdentify('ssni00321.mp4');
expect(id.kind, PanScrapeKind.cid);
expect(id.cid, 'ssni00321');
});

test('国产厂牌 → domestic，钥匙走 dom: 前缀', () {
final id = panIdentify('麻豆传媒 MD-123 出品.mp4');
expect(id.kind, PanScrapeKind.domestic);
expect(id.stableKey, startsWith('dom:'));
});

test('无番号国产 → domestic，钥匙用标题不再是空 code:', () {
final id = panIdentify('麻豆传媒 新作发布.mp4');
expect(id.kind, PanScrapeKind.domestic);
expect(id.stableKey, startsWith('dom:t:'));
expect(id.stableKey, isNot('code:'));
});

test('素人前缀 SIRO → amateur', () {
final id = panIdentify('SIRO-1234.mp4');
expect(id.kind, PanScrapeKind.amateur);
expect(id.chainKey, 'amateur');
});

test('无番号带素人词 → amateur', () {
final id = panIdentify('素人 街头采访特辑.mp4');
expect(id.kind, PanScrapeKind.amateur);
});

test('欧美厂牌 → western', () {
final id = panIdentify('Brazzers.2024.New.Release.mp4');
expect(id.kind, PanScrapeKind.western);
expect(id.chainKey, 'western');
});

test('自拍标记 → selfShot 一等分型（不混国产链）', () {
final id = panIdentify('国产自拍泄密 情侣酒店.mp4');
expect(id.kind, PanScrapeKind.selfShot);
expect(id.chainKey, 'self_shot');
expect(id.stableKey, startsWith('self:'));
});

test('探花标记 → selfShot', () {
final id = panIdentify('探花郎 约了个妹子.mp4');
expect(id.kind, PanScrapeKind.selfShot);
});

test('普通影视 → film', () {
final id = panIdentify('庆余年.S01E01.2024.mp4');
expect(id.kind, PanScrapeKind.film);
});

test('解析不出剧名 → unknown（不默认落影视）', () {
final id = panIdentify('第1集.mp4');
expect(id.kind, PanScrapeKind.unknown);
expect(id.chainKey, 'unknown');
});
});

group('panIsContainerFolderName 容器夹判定', () {
test('纯分类词是容器', () {
expect(panIsContainerFolderName('电影'), isTrue);
expect(panIsContainerFolderName('电视剧'), isTrue);
expect(panIsContainerFolderName('未分类'), isTrue);
});

test('分类词拼合是容器', () {
expect(panIsContainerFolderName('国产电影'), isTrue);
expect(panIsContainerFolderName('电影电视剧'), isTrue);
expect(panIsContainerFolderName('电视剧合集'), isTrue);
expect(panIsContainerFolderName('2024电影'), isTrue);
expect(panIsContainerFolderName(''), isTrue);
});

test('正常片名含分类词不误伤', () {
expect(panIsContainerFolderName('电影之神'), isFalse);
expect(panIsContainerFolderName('电视剧场外故事'), isFalse);
expect(panIsContainerFolderName('SSIS-123'), isFalse);
expect(panIsContainerFolderName('庆余年'), isFalse);
});

test('容器名识别归 unknown（不出作品）', () {
expect(panIdentify('电影').kind, PanScrapeKind.unknown);
expect(panIdentify('国产电影').kind, PanScrapeKind.unknown);
});
});
}
