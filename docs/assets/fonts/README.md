# 字体说明

`noto-sans-sc.woff2` 与 `nunito.woff2` 是从官方开源可变字体按本页文案裁剪出来的页面子集，随站点本地托管，不请求任何第三方字体域名。

- **Noto Sans SC**（正文与标题，字重 400–900）：Copyright 2014-2021 Adobe，SIL Open Font License 1.1，见 `OFL-NotoSansSC.txt`
- **Nunito**（英文与数字，字重 700–900）：Copyright 2014 The Nunito Project Authors，SIL Open Font License 1.1，见 `OFL-Nunito.txt`

两套字体只包含当前 `index.html` 用到的字符（约 622 个），合计约 157 KB。如果后续新增文案出现缺字，浏览器会自动回退到系统字体（PingFang SC / 微软雅黑）；想补齐字形时用官方 OFL 可变字体重新裁剪即可：

```bash
# 需要 Python 3 + fonttools + brotli
python3 - <<'PY'
from pathlib import Path
s = Path('index.html').read_text()
ascii_set = ''.join(chr(i) for i in range(32, 127))
chars = ''.join(sorted(set(s + ascii_set + '，。！？：；、“”‘’（）《》—…·→←↑↓×／～「」【】')))
Path('/tmp/site-chars.txt').write_text(chars)
PY

# Noto Sans SC：[wght] 限到 400–900；Nunito：[wght] 限到 700–900
pyftsubset NotoSansSC-lim.ttf --text-file=/tmp/site-chars.txt --flavor=woff2 \
  --layout-features='kern,liga,locl' --no-hinting --desubroutinize \
  --output-file=assets/fonts/noto-sans-sc.woff2

pyftsubset Nunito-lim.ttf --text-file=/tmp/site-chars.txt --flavor=woff2 \
  --layout-features='kern,liga,locl' --no-hinting --desubroutinize \
  --output-file=assets/fonts/nunito.woff2
```

官方源文件：
- `https://github.com/google/fonts/raw/main/ofl/notosanssc/NotoSansSC%5Bwght%5D.ttf`
- `https://github.com/google/fonts/raw/main/ofl/nunito/Nunito%5Bwght%5D.ttf`
