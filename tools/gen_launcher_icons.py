# -*- coding: utf-8 -*-
# 一键生成桌面图标全套（2026-09-26 升级：源图参数化 + 自动 trim 白边 + 外部白底透明化 + app_icon.png 一并生成）
#   用法：python tools/gen_launcher_icons.py [源图路径]
#     源图缺省 assets/icons/logo2.png；传 assets/icons/logo3.png 即绿版。
#   流程：源图 -> trim 白边（亮度阈值 bbox 正方形包络，主体撑满画布）
#              -> 外部白底透明化（从边缘 flood「亮且低绿度」，主体内部白色元素不连通故保留）
#              -> Android 5 档 ic_launcher.png（bg 色底+图标铺满，老设备/回退）
#                 5 档 ic_launcher_foreground.png（透明画布+图标缩 66% 居中，照抄 adaptive 布局）
#                 colors.xml ic_launcher_bg 同步（取图标主色压暗，squircle 缝隙处露出）
#                 windows/runner/resources/app_icon.ico（RGBA 多尺寸 256..16，EXE/标题栏图标，编译期资源）
#                 assets/images/app_icon.png（192 RGBA，profile/about 展示用）
#   预览：tmp/launcher_preview.png（圆形遮罩 adaptive 效果 + 传统方形效果 + app_icon 圆形形态）
from PIL import Image, ImageFilter, ImageDraw
import numpy as np
import re, os, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))  # 仓库根（tools/ 上级）
SRC = sys.argv[1] if len(sys.argv) > 1 else os.path.join('assets', 'icons', 'logo2.png')
if not os.path.isabs(SRC):
    SRC = os.path.join(ROOT, SRC)
RES = os.path.join(ROOT, 'android', 'app', 'src', 'main', 'res')
ICO = os.path.join(ROOT, 'windows', 'runner', 'resources', 'app_icon.ico')
COLORS_XML = os.path.join(RES, 'values', 'colors.xml')
APP_ICON = os.path.join(ROOT, 'assets', 'images', 'app_icon.png')
FG_RATIO = 0.66   # foreground 图形占画布比例（照抄旧 fg：内容 bbox 0.17-0.83）

DENSITIES = {'mdpi': 1.0, 'hdpi': 1.5, 'xhdpi': 2.0, 'xxhdpi': 3.0, 'xxxhdpi': 4.0}
BASE = 48  # mdpi ic_launcher 基准尺寸

def flood_from_edge(low):
    """与图像边缘连通的 low 区域（迭代传播）"""
    ext = np.zeros_like(low)
    ext[0, :] = low[0, :]
    ext[-1, :] = low[-1, :]
    ext[:, 0] = low[:, 0]
    ext[:, -1] = low[:, -1]
    while True:
        grow = ext.copy()
        grow[1:, :] |= ext[:-1, :]
        grow[:-1, :] |= ext[1:, :]
        grow[:, 1:] |= ext[:, :-1]
        grow[:, :-1] |= ext[:, 1:]
        grow &= low
        if (grow == ext).all():
            return ext
        ext = grow

# 1. 读源 + trim 白边：亮度 < 245 视为主体（纯白底 ~255），正方形包络中心对齐
raw = Image.open(SRC).convert('RGB')
arr = np.asarray(raw).astype(np.int16)
L = arr.mean(axis=2)
ys, xs = np.where(L < 245)
bx = (int(xs.min()), int(ys.min()), int(xs.max()) + 1, int(ys.max()) + 1)
h, w = bx[3] - bx[1], bx[2] - bx[0]
side = max(w, h)
l, t = bx[0] + w // 2 - side // 2, bx[1] + h // 2 - side // 2
# 包络可能超出源图边界：以白底色 (255) pad 后再裁
pad = max(0 - l, 0 - t, l + side - raw.width, t + side - raw.height, 0)
src = raw.crop((l, t, l + side, t + side)) if pad == 0 else \
    raw.crop((l - pad, t - pad, l + side + pad, t + side + pad)).crop(
        (pad, pad, pad + side, pad + side))
print('源图', raw.size, SRC if os.path.isabs(SRC) else os.path.relpath(SRC, ROOT),
      '-> trim bbox', bx, '正方形', side)

# 2. 外部白底透明化：从边缘 flood「亮且低绿度」的底色（squircle 圆角外的白角）；
#    主体内部白色元素（图形/文字）与外部不连通，保留不透明。
a = np.asarray(src).astype(np.int16)
Li = a.mean(axis=2)
spread = a.max(axis=2) - a.min(axis=2)
ext = flood_from_edge((Li > 232) & (spread < 24))
alpha = np.where(ext, 0, 255).astype(np.uint8)
print('外部白底占比 %.1f%%（应≈圆角外区域）' % (100.0 * ext.sum() / ext.size))

al = Image.fromarray(alpha).filter(ImageFilter.GaussianBlur(0.8))
rgba = np.dstack([np.asarray(src), np.asarray(al)])
src = Image.fromarray(rgba, 'RGBA')

# 3. adaptive 底色：图标非透明像素中位色压暗（squircle 与遮罩形之间缝隙的露出色）
b = np.asarray(src)
op = b[b[:, :, 3] > 128][:, :3]
med = np.median(op, axis=0)
bg_rgb = tuple(int(v * 0.80) for v in med)
bg_hex = '#%02X%02X%02X' % bg_rgb
print('主色中位', tuple(int(v) for v in med), '-> ic_launcher_bg', bg_hex)

def paste_full(size, rgb=True):
    """传统 launcher：bg 色底 + 图标铺满（squircle 自带圆角，透明角露底色）"""
    out = Image.new('RGBA', (size, size), bg_rgb + (255,))
    ic = src.resize((size, size), Image.LANCZOS)
    out.alpha_composite(ic)
    return out.convert('RGB') if rgb else out

def paste_fg(size):
    """adaptive foreground：透明画布 + 图标缩 FG_RATIO 居中"""
    out = Image.new('RGBA', (size, size), (0, 0, 0, 0))
    n = int(round(size * FG_RATIO))
    ic = src.resize((n, n), Image.LANCZOS)
    out.alpha_composite(ic, ((size - n) // 2, (size - n) // 2))
    return out

# 4. Android 五档密度
for dpi, mult in DENSITIES.items():
    d = os.path.join(RES, 'mipmap-' + dpi)
    s = int(round(BASE * mult))
    fg_s = int(round(108 * mult))  # fg 基准 mdpi=108dp（与现有资源 108/162/216/324/432 对齐）
    paste_full(s).save(os.path.join(d, 'ic_launcher.png'))
    paste_fg(fg_s).save(os.path.join(d, 'ic_launcher_foreground.png'))
    print('mipmap-%-7s ic_launcher=%3d fg=%3d' % (dpi + '/:', s, fg_s))

# 5. colors.xml 底色替换
xml = open(COLORS_XML, encoding='utf-8').read()
new_xml, nsub = re.subn(r'(<color name="ic_launcher_bg">)#[0-9A-Fa-f]{6,8}(</color>)',
                        r'\g<1>%s\g<2>' % bg_hex, xml)
assert nsub == 1, 'colors.xml 未命中 ic_launcher_bg'
open(COLORS_XML, 'w', encoding='utf-8', newline='').write(new_xml)
print('colors.xml ic_launcher_bg ->', bg_hex)

# 6. Windows ico（RGBA 多尺寸）
ico_src = src.resize((256, 256), Image.LANCZOS)
ico_src.save(ICO, format='ICO', sizes=[(256, 256), (128, 128), (64, 64), (48, 48), (32, 32), (16, 16)])
chk = Image.open(ICO)
print('ico:', ICO, '帧尺寸', sorted(chk.info.get('sizes', [])) or '256(默认)', chk.mode)

# 7. app 内展示图标（profile/about，ClipOval 圆形裁剪消费）
app_icon = src.resize((192, 192), Image.LANCZOS)
app_icon.save(APP_ICON)
print('app_icon:', os.path.relpath(APP_ICON, ROOT), app_icon.size, app_icon.mode)

# 8. Android 通知栏剪影 ic_notification（drawable-*dpi，24dp 基准 24/36/48/72/96）：
#    通知 small icon 规范是单色剪影（系统只渲染 alpha 并染色）。形状 = 源图 alpha（squircle），
#    镂空 = 低饱和亮色区域（白色播放三角/声波/S——软掩码保边缘平滑），通知栏上图形可辨。
b = np.asarray(src).astype(np.float64)
shape_a = b[:, :, 3] / 255.0
Li2 = b[:, :, :3].mean(axis=2)
spread2 = b[:, :, :3].max(axis=2) - b[:, :, :3].min(axis=2)
whiteness = np.clip((35 - spread2) / 25.0, 0, 1) * np.clip((Li2 - 180) / 50.0, 0, 1)
sil = np.clip(shape_a * (1 - whiteness), 0, 1)
sil_im = Image.fromarray((sil * 255).astype(np.uint8), 'L')
NOTIF_BASE = 24  # mdpi 通知图标基准 dp
for dpi, mult in DENSITIES.items():
    d = os.path.join(RES, 'drawable-' + dpi)
    os.makedirs(d, exist_ok=True)
    n = int(round(NOTIF_BASE * mult))
    sil_im.resize((n, n), Image.LANCZOS).save(os.path.join(d, 'ic_notification.png'))
print('notification silhouette: drawable-*dpi ic_notification.png 24..96')

# 9. 预览：圆形遮罩 adaptive 效果（遮罩圆=61% 画布，真实比例）+ 传统方形 + app_icon 圆形
S = 192
fg = paste_fg(S * 2).resize((S, S), Image.LANCZOS)  # 过采样抗锯齿
circ = Image.new('RGBA', (S, S), (40, 40, 40, 255))
mask = Image.new('L', (S, S), 0)
d = int(round(S * 0.61))  # 可视区直径 = 66/108 画布
ImageDraw.Draw(mask).ellipse(((S - d) // 2, (S - d) // 2, (S + d) // 2, (S + d) // 2), fill=255)
bg_layer = Image.new('RGBA', (S, S), bg_rgb + (255,))
circ.paste(bg_layer, (0, 0), mask)
circ.paste(fg, (0, 0), Image.composite(fg.split()[3], Image.new('L', (S, S), 0), mask))
sq = paste_full(S)
appc = Image.new('RGBA', (S, S), (255, 255, 255, 255))
appc.alpha_composite(app_icon.resize((S, S), Image.LANCZOS))
r = S / 2.0
cp = appc.load()
for y in range(S):
    for x in range(S):
        if (x - r + 0.5) ** 2 + (y - r + 0.5) ** 2 > r * r:
            cp[x, y] = (40, 40, 40, 255)
board = Image.new('RGBA', (S * 3 + 60, S), (255, 255, 255, 255))
board.paste(circ.convert('RGB'), (0, 0))
board.paste(sq, (S + 30, 0))
board.paste(appc.convert('RGB'), (2 * S + 60, 0))
board.convert('RGB').save(os.path.join(ROOT, 'tmp', 'launcher_preview.png'))
print('preview: tmp/launcher_preview.png (左=adaptive 圆遮罩, 中=传统方形, 右=app_icon 圆形)')
