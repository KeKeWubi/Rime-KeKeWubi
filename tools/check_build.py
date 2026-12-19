#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
部署自检 —— 重新部署之后跑一次，确认关键产物都在、索引和词库对得上。

用法（在 Rime 用户目录下，也就是本包解压后的那一层）：
    python tools/check_build.py
Windows 也可以直接双击 tools/check_build.bat。

它检查六件事：
1. build/ 里有没有三套方案的 .table.bin（五笔主词典编译成功）；
2. build/ 里有没有 keke_wubi_pinyin.table.bin / prism / reverse
   —— 少了这个，临时拼音（按 z 打拼音）会静默失效，只写日志不报错；
3. lua/keke_fuzzy_z_XX.idx 的签名和 keke_wubi_dict/ 下三本词库的**全字节**哈希是否对得上
   （每一字节都参与运算，改动任意一个字节都会暴露，不存在采样窗口外的盲区）
   —— 对不上说明词库改过但索引没重建，万能 Z 会静默回退为全表扫描（内存升高、按 z 变慢，不会读错位），
   这一项判定为 FAIL（不是警告）；
4. 拼音这一套（根目录薄壳 keke_wubi_pinyin.dict.yaml、数据本体 keke_wubi_dict/keke_wubi_global_pinyin.dict.yaml、
   依赖方案 keke_wubi_pinyin.schema.yaml）的名字是否互相对得上，且没有任何 name 带目录分隔符；
5. 词库卫生：字段首尾多余空格、空白词条（会变成看不见的候选）；
6. 拼音前缀补全的三处闸门（recognizer 的 keke_pinyin 正则、拼音翻译器的 tags、
   enable_completion: true）是否齐全 —— 少一样就会退回「zwom 打不出词」或
   「单打 z 把 24 万条拼音整库展开」。
"""
import os, struct, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BUILD = os.path.join(ROOT, "build")
VERS = ("86", "98", "nc")
ok = True

MASK = 0xFFFFFFFF

def update_dict_sig(h, path):
    """全字节滚动哈希，与 lua/keke_wubi_fuzzy_z.lua、tools/gen_fuzzy_idx.py、
    tools/gen_fuzzy_idx.ps1 逐位一致：
        h = (h * 131 + 文件字节数) & 0xFFFFFFFF
        再按 4 字节小端无符号字逐字 h = (h * 131 + 字) & 0xFFFFFFFF（末尾补 0）
    """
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

def say(tag, msg):
    global ok
    if tag == "FAIL":
        ok = False
    print("[%s] %s" % (tag, msg))

if not os.path.isdir(BUILD):
    say("FAIL", "找不到 %s，请先在输入法里执行一次「重新部署」再跑本脚本。" % BUILD)
    sys.exit(1)

for v in VERS:
    for suffix in (".table.bin", ".prism.bin"):
        f = os.path.join(BUILD, "keke_wubi_%s%s" % (v, suffix))
        say(" OK " if os.path.exists(f) else "FAIL",
            "keke_wubi_%s%s" % (v, suffix) + ("" if os.path.exists(f) else " 缺失（五笔主词典没编译成功）"))

for suffix in (".table.bin", ".prism.bin", ".reverse.bin"):
    f = os.path.join(BUILD, "keke_wubi_pinyin" + suffix)
    if os.path.exists(f):
        say(" OK ", "keke_wubi_pinyin%s（临时拼音可用）" % suffix)
    elif suffix == ".table.bin":
        say("FAIL", "keke_wubi_pinyin.table.bin 缺失 → 按 z 打拼音不会出候选。"
                    "请确认根目录有 keke_wubi_pinyin.dict.yaml 和 keke_wubi_pinyin.schema.yaml，"
                    "且三套 schema 的 schema/dependencies 里有 keke_wubi_pinyin")
    else:
        say("FAIL", "keke_wubi_pinyin%s 缺失 → 词典编译半途失败，整个部署可能已中断"
                    "（Windows 上常见于词典 name 里带了目录分隔符）" % suffix)

for v in VERS:
    idx = os.path.join(ROOT, "lua", "keke_fuzzy_z_%s.idx" % v)
    if not os.path.exists(idx):
        say("FAIL", "lua/keke_fuzzy_z_%s.idx 缺失" % v)
        continue
    with open(idx, "rb") as f:
        head = f.read(24)
    if head[:4] != b"KKEZ":
        say("FAIL", "keke_fuzzy_z_%s.idx 头部不对，可能已损坏" % v)
        continue
    n, sig = struct.unpack("<II", head[8:16])
    calc = 0
    for t in ("common", "system", "rare"):
        path = os.path.join(ROOT, "keke_wubi_dict", "keke_wubi_%s_%s.dict.yaml" % (v, t))
        if not os.path.exists(path):
            say("FAIL", "找不到词库 %s（索引校验无法完成）" % path)
            calc = None
            break
        calc = update_dict_sig(calc, path)
    if calc is None:
        continue
    calc = (calc ^ n) & 0xFFFFFFFF
    if calc == sig:
        say(" OK ", "keke_fuzzy_z_%s.idx 与词库一致（%d 条）" % (v, n))
    else:
        say("FAIL", "keke_fuzzy_z_%s.idx 与词库**不一致**：词库改过但索引没重建。"
                    "此时万能 Z 会静默回退为全表扫描（内存升高、按 z 变慢，不会读错位）。"
                    "请跑 tools/gen_fuzzy_idx.py 重建后再验一次。" % v)

def read_name(path):
    if not os.path.exists(path):
        return None
    for line in open(path, encoding="utf-8"):
        if line.startswith("name:"):
            return line.split(":", 1)[1].strip()
    return ""

wrapper = os.path.join(ROOT, "keke_wubi_pinyin.dict.yaml")
data = os.path.join(ROOT, "keke_wubi_dict", "keke_wubi_global_pinyin.dict.yaml")
dep = os.path.join(ROOT, "keke_wubi_pinyin.schema.yaml")

if os.path.exists(wrapper):
    say(" OK " if read_name(wrapper) == "keke_wubi_pinyin" else "FAIL",
        "根目录薄壳 keke_wubi_pinyin.dict.yaml（name=%r）" % read_name(wrapper))
    body = open(wrapper, encoding="utf-8").read()
    say(" OK " if "keke_wubi_dict/keke_wubi_global_pinyin" in body else "FAIL",
        "薄壳的 import_tables 指向 keke_wubi_dict/keke_wubi_global_pinyin"
        if "keke_wubi_dict/keke_wubi_global_pinyin" in body else
        "薄壳的 import_tables 没指向 keke_wubi_dict/keke_wubi_global_pinyin")
else:
    say("FAIL", "根目录缺 keke_wubi_pinyin.dict.yaml，拼音词典不会被编译")

if os.path.exists(data):
    nm = read_name(data)
    say(" OK " if (nm and "/" not in nm and "\\" not in nm) else "FAIL",
        "数据本体在 keke_wubi_dict/，name=%r%s" % (nm, "" if (nm and "/" not in nm) else "（name 里不能有目录分隔符）"))
else:
    say("FAIL", "缺 keke_wubi_dict/keke_wubi_global_pinyin.dict.yaml（约 10.3 万条拼音数据本体）")

if os.path.exists(dep):
    body = open(dep, encoding="utf-8").read()
    say(" OK " if "dictionary: keke_wubi_pinyin" in body else "FAIL",
        "依赖方案 keke_wubi_pinyin.schema.yaml 的 dictionary 指向薄壳"
        if "dictionary: keke_wubi_pinyin" in body else
        "依赖方案的 translator/dictionary 不是 keke_wubi_pinyin")
else:
    say("FAIL", "根目录缺 keke_wubi_pinyin.schema.yaml，拼音词典不会被编译")

for v in VERS:
    sc = os.path.join(ROOT, "keke_wubi_%s.schema.yaml" % v)
    if os.path.exists(sc):
        body = open(sc, encoding="utf-8").read()
        good = ("dictionary: keke_wubi_pinyin" in body) and ("keke_wubi_pinyin" in body.split("dependencies")[-1][:200])
        say(" OK " if good else "FAIL",
            "keke_wubi_%s.schema.yaml 已挂上依赖与词典名" % v
            if good else "keke_wubi_%s.schema.yaml 的 dependencies 或 keke_wubi_pinyin 段没指向新名字" % v)

PATTERN = '"^z[a-z]+$"'

def section(body, key):
    """取某个顶层键下面的整段内容（顶层键按「行首顶格 + 结尾冒号」识别）。"""
    out, inside = [], False
    for line in body.split("\n"):
        if line and not line[0].isspace() and line.rstrip().endswith(":"):
            inside = (line.strip()[:-1] == key)
            continue
        if inside:
            out.append(line)
    return "\n".join(out)

for v in VERS:
    sc = os.path.join(ROOT, "keke_wubi_%s.schema.yaml" % v)
    if not os.path.exists(sc):
        continue
    body = open(sc, encoding="utf-8").read()
    rec, pin = section(body, "recognizer"), section(body, "keke_wubi_pinyin")
    has_pat = ("keke_pinyin:" in rec) and ("z[a-z]+$" in rec)
    has_tag = "keke_pinyin" in pin and "tags:" in pin
    has_comp = "enable_completion: true" in pin
    if has_pat and has_tag and has_comp:
        say(" OK ", "keke_wubi_%s.schema.yaml 拼音闸门齐全（z+1 字母起命中拼音段；单 z 仍走万能Z）" % v)
    else:
        miss = []
        if not has_pat:
            miss.append("recognizer/patterns 缺 keke_pinyin: %s" % PATTERN)
        if not has_tag:
            miss.append("拼音翻译器缺 tags: [keke_pinyin]")
        if not has_comp:
            miss.append("拼音翻译器 enable_completion 不是 true")
        say("FAIL", "keke_wubi_%s.schema.yaml 拼音前缀补全出问题：%s" % (v, "；".join(miss)))

WEIRD = " \t\u3000\u00a0\u200b"
dirty = []
for v in VERS:
    for t in ("common", "system", "rare", "user"):
        p = os.path.join(ROOT, "keke_wubi_dict", "keke_wubi_%s_%s.dict.yaml" % (v, t))
        if not os.path.exists(p):
            continue
        in_header = True
        with open(p, encoding="utf-8", errors="ignore") as f:
            for i, line in enumerate(f, 1):
                line = line.rstrip("\n").rstrip("\r")
                if in_header:
                    if line.strip() == "...":
                        in_header = False
                    continue
                if not line.strip(WEIRD) or line.lstrip().startswith("#"):
                    continue
                parts = line.split("\t")
                if len(parts) < 2 or parts[0].strip(WEIRD) == "" or parts[1].strip(WEIRD) == "":
                    dirty.append("%s:%d 空白/残缺词条" % (os.path.basename(p), i))
                elif "\t".join(x.strip(WEIRD) for x in parts) != line:
                    dirty.append("%s:%d 字段首尾空格" % (os.path.basename(p), i))
if dirty:
    say("FAIL", "词库有 %d 处脏数据（前 3 条：%s）。请按提示的文件名和行号手动清理，"
                "修完记得重建索引（三本 common/system/rare 任改一个字节，idx 签名就失效）" % (len(dirty), "；".join(dirty[:3])))
else:
    say(" OK ", "词库无多余空格 / 空白词条")

print()
print("全部通过，可以放心用。" if ok else "有问题，按上面 FAIL 项的提示处理。")
sys.exit(0 if ok else 2)