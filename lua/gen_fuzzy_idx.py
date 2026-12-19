#!/usr/bin/env python3
"""生成万能Z 紧凑二进制索引 keke_fuzzy_z_<ver>.idx

格式：
  header(24B): 'KKEZ'(4B) | ver u8 | 3B pad | n u32 | sig u32 | data_len u32 | 4B pad
  entries: n × 8B (q u32, off u32)，按 q 升序（从第 25 字节开始，Lua 侧 entry_at = 25）
  data   : 每条 (wlen u8, tier u8, word bytes)

签名 sig（全字节覆盖，无采样盲区）：
  h = 0
  对 common / system / rare 三本词典依次：
      h = (h * 131 + 文件字节数) & 0xFFFFFFFF
      再按 4 字节小端无符号字逐字滚动（末尾不足 4 字节补 0）：
      h = (h * 131 + 字) & 0xFFFFFFFF
  h = h ^ 条目数
  与 lua/keke_wubi_fuzzy_z.lua、tools/gen_fuzzy_idx.ps1、tools/check_build.py 三处实现逐位一致。
"""
import sys, struct, os

if len(sys.argv) != 4 or sys.argv[2] not in ("86", "98", "nc"):
    print("用法: python3 gen_fuzzy_idx.py <Rime目录> <86|98|nc> <输出.idx>")
    print("（目录支持 ~ 与 %APPDATA% 写法，cmd / PowerShell / bash 通用）")
    print("示例: python3 gen_fuzzy_idx.py ~/Library/Rime 86 ~/Library/Rime/lua/keke_fuzzy_z_86.idx")
    sys.exit(1)

RIME = os.path.expanduser(os.path.expandvars(sys.argv[1]))
VER = sys.argv[2]
OUT = os.path.expanduser(os.path.expandvars(sys.argv[3]))

def q_of(code):
    if not (1 <= len(code) <= 4):
        return None
    v = 0
    for ch in code:
        if not ('a' <= ch <= 'z'):
            return None
        v = v * 26 + (ord(ch) - 97)
    return len(code) * 1048576 + v

groups = [(1, f"keke_wubi_dict/keke_wubi_{VER}_common"), (2, f"keke_wubi_dict/keke_wubi_{VER}_system"), (3, f"keke_wubi_dict/keke_wubi_{VER}_rare")]

seen = set()
recs = []
sizes = {}
for tier, name in groups:
    path = os.path.join(RIME, name + ".dict.yaml")
    if not os.path.exists(path):
        raise SystemExit(f"错误：缺少词典文件 {path}（三本必须齐全，否则生成的索引无效）")
    sizes[name] = os.path.getsize(path)
    in_header = True
    with open(path, "rb") as f:
        for raw in f:
            line = raw.decode("utf-8", "ignore").rstrip("\r\n")
            if in_header:
                if line.startswith("..."):
                    in_header = False
                continue
            if not line or line.lstrip().startswith("#"):
                continue
            parts = line.split("\t")
            if len(parts) < 2:
                continue
            word = parts[0].strip()
            code = parts[1].strip()
            if len(word) != 1:
                continue
            q = q_of(code)
            if q is None:
                continue
            key = (q, word)
            if key in seen:
                continue
            seen.add(key)
            recs.append((q, word, tier))

recs.sort(key=lambda r: r[0])

data = bytearray()
entries = []
off = 0
for q, word, tier in recs:
    wb = word.encode("utf-8")
    if len(wb) > 255:
        continue
    entries.append((q, off))
    data.append(len(wb)); data.append(tier)
    data.extend(wb)
    off += 2 + len(wb)

MASK = 0xFFFFFFFF

def update_dict_sig(h, path):
    """全字节滚动哈希：文件字节数 + 每个 4 字节小端字（末尾不足 4 字节补 0）。
    每个字节都参与运算，不再有"采样窗口之外的改动查不出来"的盲区。"""
    h = (h * 131 + os.path.getsize(path)) & MASK
    with open(path, "rb") as f:
        buf = f.read()
    body = len(buf) - (len(buf) % 4)
    for (w,) in struct.iter_unpack("<I", buf[:body]):
        h = (h * 131 + w) & MASK
    if body != len(buf):
        tail = buf[body:]
        w = int.from_bytes(tail + b"\0" * (4 - len(tail)), "little")
        h = (h * 131 + w) & MASK
    return h

sig = 0
for tier, name in groups:
    sig = update_dict_sig(sig, os.path.join(RIME, name + ".dict.yaml"))
sig = (sig ^ len(entries)) & 0xFFFFFFFF

with open(OUT, "wb") as f:
    f.write(b"KKEZ")
    f.write(struct.pack("<B3xIII4x", 1, len(entries), sig, len(data)))
    for q, o in entries:
        f.write(struct.pack("<II", q, o))
    f.write(bytes(data))

print(f"{VER}: 条目 {len(entries)}  data {len(data)}  文件 {os.path.getsize(OUT)}  sig {sig}")