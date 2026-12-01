import time
class Spider:
    _sec = 1.5
    def __init__(self, t4_api=''):
        self.t4_api = t4_api
    def init(self, ext=''):
        time.sleep(self._sec)
        return {'status': 'ok'}
    def homeContent(self, f):
        return {'class': []}
