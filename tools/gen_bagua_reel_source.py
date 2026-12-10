# -*- coding: utf-8 -*-
# 多源合映定稿图标源图合成（2026-12-01，用户定版：八卦金框＋胶片卷女优头像款）
#   用法：python tools/gen_bagua_reel_source.py <原图> <头像目录> <输出目录>
#     原图    = 用户发来的八卦胶片图（豆包生成，1536 方图）
#     头像目录 = 按 NN_名字.jpg 命名的演员库真人头像（00=中央主角，01..09=环上依次）
#     输出目录 = 写 master.png（定稿源图）/ reel_base.png / reel_ring.png / frames/
#   合成口径（用户逐条）：
#     - 八边形撑满正方形、边贴边；角部不用黑——深古铜渐变补齐（框体自身暗调）
#     - 胶卷 9 格，每格一位女优头像（排行榜名次序，中央=第 1 名，环上=第 2..10 名）
#     - 齿孔双环保留胶片感；中央主角头像最大居中＋金环描边
#   产物：master 定稿源图（喂 gen_launcher_icons 出全套）、
#         reel_base/reel_ring 动态版双层（应用内旋转）、frames/ 小部件 12 帧。
from PIL import Image, ImageDraw, ImageFilter
import math, os, sys, glob

SS = 2048            # 合成画布（超采样，末尾降到 1024）
OUT = 1024
CX = CY = SS // 2
# 半径（SS 尺度，由原图实测 r×(2048/1512) 换算）
R_DISC = 338         # 中央圆盘
R_BAND_IN = 348      # 胶片带内缘
R_WEDGE_IN = 398     # 格内容内缘
R_WEDGE_OUT = 690    # 格内容外缘
R_BAND_OUT = 735     # 胶片带外缘
R_SPK_IN = 372       # 内齿孔环
R_SPK_OUT = 714      # 外齿孔环
N_WEDGES = 9
GAP_DEG = 4.0        # 格间黑隔条（度）

def cover_crop(im, tw, th, cy_frac=0.42):
    """按目标宽高比 cover 裁切；cy_frac=裁切窗中心在原图高度的比例（保脸）。"""
    w, h = im.size
    ta = tw / th
    if w / h > ta:
        nw = int(h * ta); x0 = (w - nw) // 2
        box = (x0, 0, x0 + nw, h)
    else:
        nh = int(w / ta); cy = int(h * cy_frac)
        y0 = min(max(cy - nh // 2, 0), h - nh)
        box = (0, y0, w, y0 + nh)
    return im.crop(box).resize((tw, th), Image.LANCZOS)

def sector_mask(r0, r1, a0, a1):
    """环形扇区掩码（角度为图像平面角，y 向下，顺时针为正）。"""
    m = Image.new('L', (SS, SS), 0)
    d = ImageDraw.Draw(m)
    steps = max(8, int(abs(a1 - a0) / 2))
    pts = []
    for i in range(steps + 1):
        t = math.radians(a0 + (a1 - a0) * i / steps)
        pts.append((CX + r1 * math.cos(t), CY + r1 * math.sin(t)))
    for i in range(steps, -1, -1):
        t = math.radians(a0 + (a1 - a0) * i / steps)
        pts.append((CX + r0 * math.cos(t), CY + r0 * math.sin(t)))
    d.polygon(pts, fill=255)
    return m

def main():
    src_path, av_dir, out_dir = sys.argv[1], sys.argv[2], sys.argv[3]
    os.makedirs(out_dir, exist_ok=True)
    os.makedirs(os.path.join(out_dir, 'frames'), exist_ok=True)
    avatars = sorted(glob.glob(os.path.join(av_dir, '*.jpg')))
    assert len(avatars) >= N_WEDGES + 1, f'头像不足：{len(avatars)}'

    # 1) 底图：裁八边形包络（原图实测 bbox x8..1517 y0..1511）→ 撑满画布
    raw = Image.open(src_path).convert('RGB')
    base = raw.crop((4, 0, 1516, 1512)).resize((SS, SS), Image.LANCZOS)

    # 2) 角部补齐：八边形外四角以深古铜竖渐变填充（非黑，框体暗调）
    grad = Image.new('RGB', (SS, SS))
    gd = ImageDraw.Draw(grad)
    top, bot = (122, 96, 44), (28, 20, 9)
    for y in range(SS):
        t = y / SS
        gd.line([(0, y), (SS, y)], fill=tuple(int(top[i] + (bot[i] - top[i]) * t) for i in range(3)))
    oct_pts = []
    for k in range(8):
        t = math.radians(22.5 + 45 * k)
        # 八边形顶点：切角正八边形，顶点在 0.924R 处（R=SS/2）
        oct_pts.append((CX + 0.9239 * CX * math.cos(t) * 1.0824,
                        CY + 0.9239 * CY * math.sin(t) * 1.0824))
    omask = Image.new('L', (SS, SS), 0)
    ImageDraw.Draw(omask).polygon(oct_pts, fill=255)
    base = Image.composite(base, grad, omask)

    # 3) 动态版底层：胶片带＋中央先抹成素面（带=近黑带面，中央=深灰圆盘占位）
    base_layer = base.copy()
    bd = ImageDraw.Draw(base_layer)
    bd.ellipse([CX - R_BAND_OUT, CY - R_BAND_OUT, CX + R_BAND_OUT, CY + R_BAND_OUT],
               fill=(12, 12, 14))
    bd.ellipse([CX - R_DISC - 14, CY - R_DISC - 14, CX + R_DISC + 14, CY + R_DISC + 14],
               fill=(24, 24, 27))

    # 4) 胶片环层（透明底）：黑带＋齿孔＋9 格头像
    ring = Image.new('RGBA', (SS, SS), (0, 0, 0, 0))
    rd = ImageDraw.Draw(ring)
    rd.ellipse([CX - R_BAND_OUT, CY - R_BAND_OUT, CX + R_BAND_OUT, CY + R_BAND_OUT],
               fill=(10, 10, 12, 255))
    rd.ellipse([CX - R_BAND_IN, CY - R_BAND_IN, CX + R_BAND_IN, CY + R_BAND_IN],
               fill=(0, 0, 0, 0))
    # 齿孔双环（浅灰圆角小矩形，切向排布）
    for r_spk, count, off in ((R_SPK_IN, 36, 0.0), (R_SPK_OUT, 36, 360 / 72)):
        for i in range(count):
            t = math.radians(i * 360 / count + off)
            x, y = CX + r_spk * math.cos(t), CY + r_spk * math.sin(t)
            hole = Image.new('RGBA', (62, 34), (0, 0, 0, 0))
            ImageDraw.Draw(hole).rounded_rectangle([0, 0, 61, 33], 8,
                                                    fill=(206, 211, 216, 255))
            hole = hole.rotate(-(i * 360 / count + off) - 90, expand=True,
                               resample=Image.BICUBIC)
            ring.alpha_composite(hole, (int(x - hole.width / 2), int(y - hole.height / 2)))
    # 9 格头像（01..09，i=0 在正上方，顺时针按名次）
    span = 360 / N_WEDGES
    for i in range(N_WEDGES):
        av = Image.open(avatars[i + 1]).convert('RGB')
        cen = -90 + i * span
        a0, a1 = cen - span / 2 + GAP_DEG / 2, cen + span / 2 - GAP_DEG / 2
        mask = sector_mask(R_WEDGE_IN, R_WEDGE_OUT, a0, a1)
        xs, ys = [], []
        for rr in (R_WEDGE_IN, R_WEDGE_OUT):
            for aa in (a0, a1):
                t = math.radians(aa)
                xs.append(CX + rr * math.cos(t)); ys.append(CY + rr * math.sin(t))
        bx0, by0, bx1, by1 = int(min(xs)), int(min(ys)), int(max(xs)), int(max(ys))
        tile = cover_crop(av, bx1 - bx0, by1 - by0)
        ring.paste(tile, (bx0, by0), mask.crop((bx0, by0, bx1, by1)))
        # 格描边（暗线保胶片分格感）
        rd = ImageDraw.Draw(ring)
        for aa in (a0, a1):
            t = math.radians(aa)
            rd.line([(CX + R_WEDGE_IN * math.cos(t), CY + R_WEDGE_IN * math.sin(t)),
                     (CX + R_WEDGE_OUT * math.cos(t), CY + R_WEDGE_OUT * math.sin(t))],
                    fill=(6, 6, 8, 255), width=5)

    # 5) 中央主角（00）＋金环
    center_av = Image.open(avatars[0]).convert('RGB')
    disc = cover_crop(center_av, R_DISC * 2, R_DISC * 2, cy_frac=0.40)
    cmask = Image.new('L', (R_DISC * 2, R_DISC * 2), 0)
    ImageDraw.Draw(cmask).ellipse([0, 0, R_DISC * 2 - 1, R_DISC * 2 - 1], fill=255)
    center_layer = Image.new('RGBA', (SS, SS), (0, 0, 0, 0))
    center_layer.paste(disc, (CX - R_DISC, CY - R_DISC), cmask)
    cd = ImageDraw.Draw(center_layer)
    cd.ellipse([CX - R_DISC - 7, CY - R_DISC - 7, CX + R_DISC + 7, CY + R_DISC + 7],
               outline=(122, 94, 28, 255), width=14)
    cd.ellipse([CX - R_DISC, CY - R_DISC, CX + R_DISC, CY + R_DISC],
               outline=(232, 199, 102, 255), width=5)

    # 6) 合成定稿 + 分层导出（降采样到 1024）
    full = base.copy().convert('RGBA')
    full.alpha_composite(ring)
    full.alpha_composite(center_layer)
    full.convert('RGB').resize((OUT, OUT), Image.LANCZOS).save(
        os.path.join(out_dir, 'master.png'))
    bl = base_layer.convert('RGBA')
    bl.alpha_composite(center_layer)
    bl.convert('RGB').resize((OUT, OUT), Image.LANCZOS).save(
        os.path.join(out_dir, 'reel_base.png'))
    ring.resize((OUT, OUT), Image.LANCZOS).save(os.path.join(out_dir, 'reel_ring.png'))

    # 7) 小部件 12 帧（360px：底层＋环每 30° 一帧）
    small_base = bl.resize((360, 360), Image.LANCZOS)
    small_ring = ring.resize((360, 360), Image.LANCZOS)
    for k in range(12):
        fr = small_base.copy()
        fr.alpha_composite(small_ring.rotate(-30 * k, resample=Image.BICUBIC,
                                             center=(180, 180)))
        fr.convert('RGB').save(os.path.join(out_dir, 'frames', f'frame_{k:02d}.png'))
    print('master/base/ring/frames written to', out_dir)

if __name__ == '__main__':
    main()
