# DsPlayer Python 运行时（Windows）站点初始化 shim：SSL 证书桥。
#
# embeddable 发行版不带系统证书桥接（openssl 默认无 CA 文件），pip/requests 联网
# 会因证书校验失败——此处把随包 cacert.pem 挂进环境变量：
#   SSL_CERT_FILE       ssl 默认上下文 / pip / urllib
#   REQUESTS_CA_BUNDLE  requests（优先级高于其内置 certifi）
# _pth 已解开 import site，本文件随 site.main() 自动加载，脚本零配置受益。
import os

_here = os.path.dirname(os.path.abspath(__file__))
_ca = os.path.join(_here, 'cacert.pem')
if os.path.isfile(_ca):
    os.environ.setdefault('SSL_CERT_FILE', _ca)
    os.environ.setdefault('REQUESTS_CA_BUNDLE', _ca)
