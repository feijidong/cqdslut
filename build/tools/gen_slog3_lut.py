#!/usr/bin/env python3
"""
生成 Sony S-Log3 / S-Gamut3.Cine -> Rec.709 (BT.709) 的基础还原 3D LUT。
用途：当用户的 LUT 是「创意 LUT」而不是「Log 转换 LUT」时，
      先把 S-Log3 还原成正常画面，再叠加创意 LUT。

说明：
- 曲线与色域矩阵按 Sony 公开的 S-Log3 公式与 S-Gamut3.Cine 色域推导；
- 高光部分使用平滑 soft-clip，避免直接截断；
- 这是工程近似实现，不是索尼官方 s709 LUT 的逐字节复刻。
"""

import math
import os

SIZE = 33                 # 33^3 网格，兼顾精度与体积
OUT_PATH = os.path.join(os.path.dirname(__file__), "..", "resources", "slog3_to_rec709.cube")

# ---------- 色彩矩阵 ----------

# S-Gamut3.Cine -> XYZ (D65)
SG3C_TO_XYZ = [
    [0.5990839208, 0.2489255161, 0.1024464905],
    [0.2150758201, 0.8850685017, -0.1001443219],
    [-0.0320658494, -0.0276583907, 1.1487819912],
]

# XYZ -> Rec.709 线性 (D65)
XYZ_TO_709 = [
    [3.2409699419, -1.5373831776, -0.4986107603],
    [-0.9692436363, 1.8759675015, 0.0415550574],
    [0.0556300797, -0.2039769589, 1.0569715142],
]


def matmul(a, b):
    return [[sum(a[i][k] * b[k][j] for k in range(3)) for j in range(3)] for i in range(3)]


SG3C_TO_709 = matmul(XYZ_TO_709, SG3C_TO_XYZ)


def apply_matrix(m, rgb):
    return [sum(m[i][j] * rgb[j] for j in range(3)) for i in range(3)]


# ---------- S-Log3 解码 ----------

ANCHOR = 171.2102946929 / 1023.0   # 中灰 18% 对应的编码值


def slog3_to_linear(v):
    """输入 0..1 的 S-Log3 编码值，输出场景线性光（0.18 = 中灰）"""
    v = max(0.0, min(1.0, v))
    if v >= ANCHOR:
        return (10.0 ** ((v * 1023.0 - 420.0) / 261.5)) * 0.19 - 0.01
    return (v * 1023.0 - 95.0) * 0.01125 / (171.2102946929 - 95.0)


def tonemap(x):
    """高光平滑压缩：0.75 以下原样通过，之上渐近到 1.0"""
    if x <= 0.75:
        return max(0.0, x)
    t = x - 0.75
    return 0.75 + 0.25 * (t / (t + 0.25))


def oetf_709(lin):
    """Rec.709 编码曲线"""
    lin = max(0.0, min(1.0, lin))
    if lin < 0.018:
        return 4.5 * lin
    return 1.099 * (lin ** 0.45) - 0.099


def main():
    os.makedirs(os.path.dirname(OUT_PATH), exist_ok=True)

    lines = []
    lines.append('TITLE "SLog3 SGamut3Cine to Rec709 (approx)"')
    lines.append(f"LUT_3D_SIZE {SIZE}")
    lines.append("DOMAIN_MIN 0.0 0.0 0.0")
    lines.append("DOMAIN_MAX 1.0 1.0 1.0")
    lines.append("")

    step = 1.0 / (SIZE - 1)

    # cube 顺序：R 变化最快，其次 G，最后 B
    for bi in range(SIZE):
        b = bi * step
        for gi in range(SIZE):
            g = gi * step
            for ri in range(SIZE):
                r = ri * step

                # 1) 解码 S-Log3
                lin = [slog3_to_linear(r), slog3_to_linear(g), slog3_to_linear(b)]

                # 2) S-Gamut3.Cine -> Rec.709 线性
                rec = apply_matrix(SG3C_TO_709, lin)

                # 3) 色调映射 + Rec.709 编码
                out = [oetf_709(tonemap(c)) for c in rec]
                lines.append(f"{out[0]:.6f} {out[1]:.6f} {out[2]:.6f}")

    with open(OUT_PATH, "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")

    size_kb = os.path.getsize(OUT_PATH) / 1024
    print(f"OK -> {OUT_PATH}  ({size_kb:.0f} KB, {SIZE}^3)")


if __name__ == "__main__":
    main()
