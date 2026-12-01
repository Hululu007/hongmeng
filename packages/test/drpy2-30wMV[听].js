
globalThis.dbName = '/storage/emulated/0/tvbox/song.db';  // 数据库路径
//const dbName = './data/mv/song.db';  // 数据库路径
globalThis.pageSize = 200; // 每页显示100条记录
globalThis.fixUrl = 'http://em.21dtv.com/songs/';
globalThis.songDb = null;

globalThis.dbQuery = function (dbName, query) {
    songDb = new DataBase(dbName);
    let data = songDb.prepare(query).all();
    songDb.close();
    return data
}

globalThis.dataKey = 'K2q3kuCJEJex1RvkrmGUX4SnTWNeLprp';

globalThis.encrypt = function (data, key, iv) {
    try {
        let encKey = CryptoJS.enc.Utf8.parse(key || dataKey);
        let encOpts = {
            padding: CryptoJS.pad.Pkcs7,
            mode: CryptoJS.mode.ECB
        };
        if (iv && iv.trim() !== '') {
            encOpts.iv = CryptoJS.enc.Utf8.parse(iv);
            encOpts.mode = CryptoJS.mode.CBC;
        }
        let encResult = CryptoJS.AES.encrypt(data, encKey, encOpts);
        return encResult.toString();
    } catch (e) {
        return null;
    }
}

globalThis.decrypt = function (encryptedData, key, iv) {
    try {
        if (!encryptedData) {
            return null;
        }
        let decKey = CryptoJS.enc.Utf8.parse(key || dataKey);
        let decOpts = {
            padding: CryptoJS.pad.Pkcs7,
            mode: CryptoJS.mode.ECB
        };
        if (iv && iv.trim() !== '') {
            decOpts.iv = CryptoJS.enc.Utf8.parse(iv);
            decOpts.mode = CryptoJS.mode.CBC;
        }
        let decResult = CryptoJS.AES.decrypt(encryptedData, decKey, decOpts);
        return decResult.toString(CryptoJS.enc.Utf8);
    } catch (e) {
        return null;
    }
}

globalThis.getSignatureFinal = function(sn, mac, timestamp) {
    // 1：拼接原始数据、魔法数字和固定盐值
    // 逻辑：MD5(sn + mac + timestamp + "-1469574415" + "MYSOTO_BOOMING")
    const message1 = `${sn}${mac}${timestamp}-1469574415MYSOTO_BOOMING`;
    const hash1 = CryptoJS.MD5(message1).toString();

    // 2：将第一阶段结果与 mac, sn 再次拼接加密
    // 逻辑：MD5(hash1 + mac + sn)
    const message2 = `${hash1}${mac}${sn}`;
    return CryptoJS.MD5(message2).toString();
}

globalThis.validator = function() {
    try {
        const timestamp = Date.now().toString();
        const sn = 'n70LMjY7fCa8OBCO8Y';
        const mac = '0A0ADB298C24';

        // 1. 生成签名
        const sign = getSignatureFinal(sn, mac, timestamp);

        // 2. 构造 JSON 字符串
        const dataObj = {
            "mac": mac,
            "sign": sign,
            "sn": sn,
            "timestamp": timestamp,
            "status": "success"
        };
        const dataStr = JSON.stringify(dataObj);

        // 3. AES 加密并返回
        return encrypt(dataStr, 'wojiubugaosunimenglalisadeyauoei', 'nglalisadeyanlei');

    } catch (e) {
        console.error("Encryption failed:", e);
        throw new Error("Local validation calculation failed");
    }
}

var rule = {
    类型: '搜索',
    title: '30wMV',
    alias: '30wMV点歌平台',
    desc: 'KTV点歌源',
    host: 'hiker://empty',
    url: '',
    searchUrl: 'hiker://empty',
    headers: {
        'User-Agent': 'PC_UA',
    },
    searchable: 0,
    quickSearch: 0,
    filterable: 1,
    double: false,
    play_parse: true,
    limit: 100,
    filter: '',
    // 推荐样式
    hikerListCol: 'icon_round_2',
    // 分类列表样式
    hikerClassListCol: 'avatar',
    // home_flag: '3-0-S',
    home_flag: '3',
    // class_flag: '3-11-S',
    class_flag: '1',
    预处理: $js.toString(() => {
        //songDb = new DataBase(dbName);
    }),
    class_parse: $js.toString(() => {
        let classes = [];
        classes.push({
            type_id: JSON.stringify({type: 'cate', id: 'cate'}),
            type_name: '类型',
            type_flag: '1'
        }, {
            type_id: JSON.stringify({type: 'singer', id: 'singer'}),
            type_name: '歌手',
            type_flag: '[CFS][CFPY]1'
        }, {
            type_id: JSON.stringify({type: 'song', id: 'song', name: '曲库', lname: '曲库'}),
            type_name: '曲库',
            type_flag: '[CFS][CFPY]1-11'
        }, {
            type_id: JSON.stringify({type: '华语歌手', id: '1'}),
            type_name: '男歌手',
            type_flag: '[CFPY][PY1][AN:喜爱歌手]2-00-S'
        }, {
            type_id: JSON.stringify({type: '华语歌手', id: '2'}),
            type_name: '女歌手',
            type_flag: '[CFPY][PY1][AN:喜爱歌手]2-00-S'
        }, {
            type_id: JSON.stringify({type: '华语歌手', id: '3'}),
            type_name: '组合歌手',
            type_flag: '[CFPY][PY1][AN:喜爱歌手]2-00-S'
        });
        input = classes;
    }),

    lazy: $js.toString(() => {
        input = input.match(/songs\/(\d+)/)[1];
        // console.log('input:', input);
        let data = JSON.stringify(encrypt(`{"number":${input}}`));
        try {
            let options = {
                headers: {
                    'User-Agent': 'okhttp/3.8.0',
                    'Connection': 'Keep-Alive',
                    'Accept-Encoding': 'gzip',
                    'validator': validator(),
                    'Content-Type': 'application/json; charset=utf-8'
                },
                method: 'post',
                data: data,
                postType: undefined,
                timeout: 5000
            };
            let res = req('http://song.mysoto.cc/lycoosong/client/v5/song/query/url', options);
            let res2 = JSON.parse(decrypt(res.content.replace('"', '')));
            // return JSON.stringify({parse: 0, url: res2.data, header: {'User-Agent': 'okhttp/3.8.0'}});
            input = {parse: 0, url: res2.data, header: {'User-Agent': 'okhttp/3.8.0'}}
        } catch (e) {
            throw new Error();
        }
        /*let {requestHost} = this;
        const parseObj = executeParse('_30wmv', requestHost, id);
        // console.log('parseObj:', parseObj);
        if (parseObj[0]) {
            const _data = req(parseObj[1]);
            const data = JSON.parse(_data.content);
            // console.log('data:', data);
            return {
                parse: 0, url: data.url, header: data.header
            }
        }*/
    }),

    一级: $js.toString(() => {
        const pg = cateObj.pg || 1;
        const extend = cateObj.extend || {};

        const pageIndex = pg - 1;
        const offset = pageIndex * pageSize; // 计算当前页的偏移量
        const cid = JSON.parse(cateObj.tid);

        let videos = [];
        let query = '';
        let data = [];
        let cnt = 0;
        if (cid.type == 'cate') {
            query = "SELECT id, name, (SELECT COUNT(*) FROM song_type WHERE category_id=song_category.id) AS num FROM song_category LIMIT " + pageSize + " OFFSET " + offset;
            data = dbQuery(dbName, query);
            data.forEach(it => {
                videos.push({
                    vod_id: JSON.stringify({type: 'type', id: it.id, name: it.name, lname: it.name}),
                    vod_name: it.name,
                    vod_remarks: it.num + '条',
                    vod_tag: 'folder',
                    vod_style: '1',
                });
            });
        } else if (cid.type == 'type') {
            query = "SELECT id, name, (SELECT COUNT(*) FROM song WHERE type_id=song_type.id) AS num"
                + " FROM song_type"
                + " WHERE category_id=" + cid.id
                + " LIMIT " + pageSize + " OFFSET " + offset;
            data = dbQuery(dbName, query);
            data.forEach(it => {
                videos.push({
                    vod_id: JSON.stringify({
                        type: 'type_song',
                        id: it.id,
                        name: it.name,
                        lname: cid.lname + '-' + it.name
                    }),
                    vod_name: it.name,
                    vod_remarks: it.num + '首',
                    vod_tag: 'folder',
                    vod_style: '[CFS][CFPY]1-11',
                });
            });
        } else if (cid.type == 'type_song') {
            let customFilter = '1';
            let wd = '';
            if (extend.custom) {
                wd = extend.custom.trim();
                const words = wd.split('-');
                if (words.length > 1) {
                    customFilter = "(singer_names like '%" + words[0] + "%' AND name like '%" + words[1] + "%')";
                } else {
                    customFilter = "(singer_names like '%" + wd + "%' OR name like '%" + wd + "%')";
                }
            } else if (extend.custom_pinyin) {
                wd = extend.custom_pinyin.trim();
                const words = wd.split('-');
                if (words.length > 1) {
                    customFilter = "(acronym like '%" + words[1] + "%' AND singer_names in (SELECT name FROM singer WHERE acronym like '%" + words[0] + "%'))";
                } else {
                    customFilter = "(acronym like '%" + wd + "%' OR singer_names in (SELECT name FROM singer WHERE acronym like '%" + wd + "%'))";
                }
            }
            query = "SELECT name, singer_names, number, format"
                + " FROM song"
                + " WHERE type_id=" + cid.id + " AND " + customFilter
                + " ORDER BY acronym COLLATE NOCASE"
                + " LIMIT " + pageSize + " OFFSET " + offset;
            data = dbQuery(dbName, query);
            data.forEach(it => {
                videos.push({
                    vod_id: fixUrl + it.number + '.' + it.format + '#' + it.singer_names + '-' + it.name + '#' + cid.lname,
                    vod_name: it.name,
                    vod_remarks: it.singer_names,
                });
            });
            if (videos.length > 1 && pg == 1) {
                query = "SELECT COUNT(*) as num FROM song WHERE type_id=" + cid.id + " AND " + customFilter;
                const d = dbQuery(dbName, query);
                videos.unshift({
                    vod_id: JSON.stringify({
                        type: 'type_song_page',
                        id: cid.id,
                        name: cid.name + (wd == '' ? '' : '-' + wd),
                        lname: cid.lname + (wd == '' ? '' : '-' + wd),
                        filter: customFilter
                    }),
                    vod_name: cid.name + (wd == '' ? '' : '-' + wd) + ' [分页]',
                    vod_remarks: d[0].num + '首 ' + Math.floor((d[0].num - 1) / pageSize + 1) + '页',
                    vod_tag: 'folder',
                    vod_style: '1',
                });
            }
        } else if (cid.type == 'type_song_page') {
            if (pg == 1) {
                query = "SELECT COUNT(*) as num FROM song WHERE type_id=" + cid.id + " AND " + cid.filter;
                data = dbQuery(dbName, query);
                if (data.length > 0) {
                    for (let i = 0; i < data[0].num; i += pageSize) {
                        const pageNo = i / pageSize + 1;
                        const name = cid.lname + (data[0].num > pageSize ? ' (第' + pageNo + '页)' : '');
                        videos.push({
                            vod_id: 'multi_type_song#' + name + '#' + cid.id + '#' + i + '#' + cid.filter,
                            vod_name: '第 ' + pageNo + ' 页',
                            vod_remarks: (i + 1) + '~' + (data[0].num > pageNo * pageSize ? i + pageSize : data[0].num)
                        });
                    }
                }
            }
        } else if (cid.type == 'singer') {
            let customFilter = '1';
            let wd = '';
            if (extend.custom) {
                wd = extend.custom.trim();
                customFilter = "singer.name like '%" + wd + "%'";
            } else if (extend.custom_pinyin) {
                wd = extend.custom_pinyin.trim();
                customFilter = "singer.acronym like '%" + wd + "%'";
            }
            query = "SELECT distinct singer.name, singer_form.name as form_name, singer_region.name as region_name, (SELECT COUNT(*) FROM song WHERE singer_names=singer.name) AS num"
                + " FROM singer left join singer_form on singer.form_id=singer_form.id left join singer_region on singer.region_id=singer_region.id"
                + " WHERE " + customFilter
                + " ORDER BY acronym COLLATE NOCASE"
                + " LIMIT " + pageSize + " OFFSET " + offset;
            data = dbQuery(dbName, query);
            data.forEach(it => {
                videos.push({
                    vod_id: 'singer#' + it.name,
                    vod_name: it.name,
                    vod_remarks: it.region_name + ' ' + it.form_name + ' ' + it.num + '首',
                });
            });
        } else if (cid.type == 'song') {
            let customFilter = '1';
            let wd = '';
            if (extend.custom) {
                wd = extend.custom.trim();
                const words = wd.split('-');
                if (words.length > 1) {
                    customFilter = "(singer_names like '%" + words[0] + "%' AND name like '%" + words[1] + "%')";
                } else {
                    customFilter = "(singer_names like '%" + wd + "%' OR name like '%" + wd + "%')";
                }
            } else if (extend.custom_pinyin) {
                wd = extend.custom_pinyin.trim();
                const words = wd.split('-');
                if (words.length > 1) {
                    customFilter = "(acronym like '%" + words[1] + "%' AND singer_names in (SELECT name FROM singer WHERE acronym like '%" + words[0] + "%'))";
                } else {
                    // customFilter = "(acronym like '%" + wd + "%' OR singer_names in (SELECT name FROM singer WHERE acronym like '%" + wd + "%'))";
                    customFilter = "(acronym like '%" + wd + "%')";
                }
            }
            query = "SELECT name, singer_names, number, format"
                + " FROM song"
                + " WHERE " + customFilter
                + " ORDER BY acronym COLLATE NOCASE"
                + " LIMIT " + pageSize + " OFFSET " + offset;
            data = dbQuery(dbName, query);
            data.forEach(it => {
                videos.push({
                    vod_id: fixUrl + it.number + '.' + it.format + '#' + it.singer_names + '-' + it.name + '#' + cid.lname,
                    vod_name: it.name,
                    vod_remarks: it.singer_names,
                });
            });
            if (videos.length > 1 && pg == 1) {
                query = "SELECT COUNT(*) as num FROM song WHERE " + customFilter;
                const d = dbQuery(dbName, query);
                videos.unshift({
                    vod_id: JSON.stringify({
                        type: 'song_page',
                        id: cid.id,
                        name: cid.name + (wd == '' ? '' : '-' + wd),
                        lname: cid.lname + (wd == '' ? '' : '-' + wd),
                        filter: customFilter
                    }),
                    vod_name: cid.name + (wd == '' ? '' : '-' + wd) + ' [分页]',
                    vod_remarks: d[0].num + '首 ' + Math.floor((d[0].num - 1) / pageSize + 1) + '页',
                    vod_tag: 'folder',
                    vod_style: '1',
                });
            }
        } else if (cid.type == 'song_page') {
            if (pg == 1) {
                query = "SELECT COUNT(*) as num FROM song WHERE " + cid.filter;
                data = dbQuery(dbName, query);
                if (data.length > 0) {
                    for (let i = 0; i < data[0].num; i += pageSize) {
                        const pageNo = i / pageSize + 1;
                        const name = cid.lname + (data[0].num > pageSize ? ' (第' + pageNo + '页)' : '');
                        videos.push({
                            vod_id: 'multi_song#' + name + '#' + i + '#' + cid.filter,
                            vod_name: '第 ' + pageNo + ' 页',
                            vod_remarks: (i + 1) + '~' + (data[0].num > pageNo * pageSize ? i + pageSize : data[0].num)
                        });
                    }
                }
            }
        } else if (cid.type == '华语歌手') {
            const cate = cid.id;
            let letter = '';
            if (extend.custom_pinyin) {
                letter = extend.custom_pinyin.substring(0, 1);
            }
            const url = `https://wapi.kuwo.cn/api/www/artist/artistInfo?category=${cate}&prefix=${letter}&pn=${pg}&rn=60`;
            const _data = req(url);
            const data = JSON.parse(_data.content).data.artistList;
            data.forEach(it => {
                videos.push({
                    vod_id: 'singer#' + it.name,
                    vod_name: it.name,
                    vod_pic: it.pic
                });
            });
        }
        VODS = videos;
    }),
    二级: $js.toString(() => {
        // const {orId} = this;
        const id = orId;
        const urls = [];
        const ids = id.split('#');
        let _stype = ids[0];
        let _sname = ids[1];
        let _vname = '';
        let _content = '';
        let query = '';
        let data = [];
        switch (_stype) {
            case 'singer':
                _vname = '歌手搜索';
                query = "SELECT name, singer_names, number, format FROM song WHERE singer_names LIKE '%" + _sname + "%' ORDER BY acronym COLLATE NOCASE LIMIT 1000";
                data = dbQuery(dbName, query);
                data.forEach(it => {
                    urls.push(it.singer_names + '-' + it.name + '$' + fixUrl + it.number + '.' + it.format);
                });
                break;
            case 'name':
                _vname = '歌名搜索';
                query = "SELECT name, singer_names, number, format FROM song WHERE name LIKE '%" + _sname + "%' ORDER BY acronym COLLATE NOCASE LIMIT 1000";
                data = dbQuery(dbName, query);
                data.forEach(it => {
                    urls.push(it.singer_names + '-' + it.name + '$' + fixUrl + it.number + '.' + it.format);
                });
                break;
            case 'all':
                _vname = '混合搜索';
                query = "SELECT name, singer_names, number, format FROM song WHERE singer_names LIKE '%" + _sname + "%' OR name LIKE '%" + _sname + "%' ORDER BY acronym COLLATE NOCASE LIMIT 1000";
                data = dbQuery(dbName, query);
                data.forEach(it => {
                    urls.push(it.singer_names + '-' + it.name + '$' + fixUrl + it.number + '.' + it.format);
                });
                break;
            case 'multi_type_song':
                _vname = '合集';
                query = "SELECT name, singer_names, number, format FROM song WHERE type_id=" + ids[2] + " AND " + ids[4] + " ORDER BY acronym COLLATE NOCASE LIMIT " + pageSize + " OFFSET " + ids[3];
                data = dbQuery(dbName, query);
                data.forEach(it => {
                    urls.push(it.singer_names + '-' + it.name + '$' + fixUrl + it.number + '.' + it.format);
                });
                break;
            case 'multi_song':
                _vname = '合集';
                query = "SELECT name, singer_names, number, format FROM song WHERE " + ids[3] + " ORDER BY acronym COLLATE NOCASE LIMIT " + pageSize + " OFFSET " + ids[2];
                data = dbQuery(dbName, query);
                data.forEach(it => {
                    urls.push(it.singer_names + '-' + it.name + '$' + fixUrl + it.number + '.' + it.format);
                });
                break;
            default:
                _vname = '单曲';
                _content = ids[2];
                urls.push(_sname + '$' + _stype);
                break;
        }

        VOD = {
            vod_id: id,
            vod_name: `${_vname}: ${_sname}`,
            vod_play_from: 'mv30w',
            vod_play_url: urls.join('#'),
            vod_content: _content
        };
    }),
    搜索: "*"
}
