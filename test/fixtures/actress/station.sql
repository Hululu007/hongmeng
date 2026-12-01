-- moyi-station-library 站点库导出
CREATE TABLE stations (key TEXT PRIMARY KEY, name TEXT, api TEXT);
INSERT INTO stations (key, name, api) VALUES ('s1', '测试站', 'https://example.com/api');
