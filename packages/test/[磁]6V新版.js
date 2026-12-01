// 磁力、普通线路和网盘混合，同libvio
var rule = {
    title: '6V新版[磁]',
    host: 'https://www.66s6.net',
    // host:'http://www.xb6v.com',
    // url: '/fyclass/index_fypage.html[/fyclass/index.html]',
    url: '/fyclassfyfilter/index_fypage.html[/fyclassfyfilter/index.html]',
    filter_url: '{{fl.class}}',
    filter: {
        "dianshiju": [{
            "key": "class",
            "name": "类型",
            "value": [{
                "n": "全部",
                "v": ""
            }, {
                "n": "国剧",
                "v": "/guoju"
            }, {
                "n": "日韩剧",
                "v": "/rihanju"
            }, {
                "n": "欧美剧",
                "v": "/oumeiju"
            }]
        }]
    },
    searchUrl: '/e/search/1index.php#show=title&tempid=1&tbname=article&mid=1&dopost=search&submit=&keyboard=**;post',
    searchable: 2,
    quickSearch: 0,
    filterable: 1,
    headers: {
        'User-Agent': 'MOBILE_UA'
    },
    timeout: 5000,
    class_parse: '#menus&&li:gt(1);a&&Text;a&&href;.*/(.*)/',
    cate_exclude: '欧美剧|旧版6v',
    play_parse: true,
    limit: 6,
    推荐: '*',
    一级: '#post_container&&li;h2&&Text;img&&src;.info_date&&Text;a&&href',
    二级: {
        "title": "#content&&h1&&Text;.info_category&&Text",
        "img": "#post_content&&img&&src",
        "desc": ";;;#post_content&&p:eq(0)&&Text;#post_content&&p:eq(2)&&Text",
        "content": "#post_content&&p:eq(1)&&Text",
        tabs: $js.toString(() => {
            if(html.includes("magnet:?xt=urn")) {
                TABS = ["磁力"];
            }
            let tabs = pdfa(html, '#content .widget h3:not(:contains(下载)):not(:contains(网盘))');
            tabs.forEach((it) => {
                let tabText = pdfh(it, "body&&Text").replace('播放地址', '在线');
                tabText = tabText.replace('（无插件 极速播放）', '一')
                    .replace('（无需安装插件）', '二')
                    .replace('三', '三')
                    .replace('四', '四');
                TABS.push(tabText);
            });
        }),
        lists: $js.toString(() => {
            log(TABS);
            pdfh = jsp.pdfh;
            pdfa = jsp.pdfa;
            pd = jsp.pd;
            LISTS = [];
            TABS.forEach(function(tab) {
                if (/磁力/.test(tab)) {
                    var d = pdfa(html, '.context #post_content table td');
                    d = d.map(function(it) {
                        var title = pdfh(it, 'a&&Text') || '磁力链接';
                        var burl = pd(it, 'a&&href') || '';
                        return title + '$' + burl;
                    });
                    d = d.filter(item => item.split('$')[1].trim() !== '');
                    if (d.length > 0) LISTS.push(d);
                } else if (/在线/.test(tab)) {
                    let playWidgets = pdfa(html, '.context .widget:has(h3:contains(播放地址))');
                    playWidgets.forEach((widget) => {
                        let playLinks = pdfa(widget, '.lBtn');
                        let playList = [];
                        playLinks.forEach((link) => {
                            let title = pdfh(link, 'a&&Text');
                            let url = pd(link, 'a&&href');
                            if (url && !url.includes('490567.xyz')) { // 过滤广告链接
                                playList.push(title + '$' + url);
                            }
                        });
                        if (playList.length > 0) {
                            LISTS.push(playList);
                        }
                    });
                }
            });
        }),
    },
    搜索: '*',
}