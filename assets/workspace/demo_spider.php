<?php
// 源脚本形态示例：与 t4_demo 源同构。require lib/spider.php 获得 BaseSpider
// （htmlParser/pdfh/pdfa/pd/fetch/fetchJson/pageResult）。
require_once __DIR__ . '/lib/spider.php';

class DemoSpider extends BaseSpider {
    public function name() { return 'demo'; }
    // homeContent/categoryContent/detailContent/playerContent/searchContent ...
}

echo "BaseSpider 可用: ", get_class(new DemoSpider()), "\n";
