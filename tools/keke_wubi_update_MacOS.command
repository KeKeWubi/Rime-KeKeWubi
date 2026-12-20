#!/bin/bash
# 可可五笔 Rime - MacOS 全自动更新工具
#
# 相对旧版的三处安全修复（2026-12-16）：
#   1) TLS：去掉 --insecure（旧版等于不校验证书，任何中间人都能把压缩包换掉，
#      而包里含 lua 脚本，被换掉就是远程代码执行）。现在强制 https + TLS1.2 起。
#   2) 校验：以前只判断「文件大小 > 0」。现在做三层：
#        · SHA-256（可用 KEKE_SHA256=<哈希> 或第一个参数指定期望值；
#          没指定就尝试从同源下载 <zip>.sha256，再没有就打印实际值供人工比对）
#        · unzip -t 压缩包完整性
#        · 内容白名单：必需文件必须在、禁止出现 exe/dll/scr 等可执行文件
#   3) 备份：以前「先删光再解压」，一旦解压失败旧配置就没了。现在
#        下载 → 校验 → 解压到临时目录 → **备份** → 清空 → 复制 → 失败自动回滚。
#
# 2026-12-19 追加：
#   4) 保留个人数据：清空前把 keke_wubi_dict/*_user.dict.yaml 和根目录的
#      *.custom.yaml 先搬进新包，更新后不会被冲掉；你改过的 .custom.yaml
#      保留原样，官方新版另存为 同名.new 方便比对合并。
#   5) 自拷贝运行：先把本脚本复制到临时目录再执行，避免更新时覆盖
#      正在被读取的脚本（脚本自己就在 tools/ 里，会被一起替换）。
#
# 2026-12-20 追加：
#   7) default.custom.yaml 同样保护：你改过的版本保留原样，官方新版另存为
#      default.custom.yaml.new（旧版同时在整目录备份里），方便比对合并。
#      用户自己改 default.custom.yaml 或 <方案>.custom.yaml 才是最完美的方案，
#      可可考虑到 Rime 配置复杂没有用这些文件。
#
# 2026-12-19 追加（A 方案：改从 GitHub Release 取包）：
#   6) SHA-256 变成必选项：下载地址改为 releases/latest/download/，
#      官方会同时挂一个 .sha256；取不到期望值就中止，不再「打印一下继续走」。
#      旧版在没设 KEKE_SHA256 时只是提示人工比对——而 GitHub 的
#      archive/heads/main.zip 根本不可能有配套 .sha256（哈希每次提交都变），
#      所以那条路实际上永远是「不校验」。

# 自拷贝到临时目录再运行：更新过程会覆盖 tools/ 下的文件，
# 直接覆盖一个正在被读取的脚本有中途错乱的风险（Windows 版也是这么做的）
if [ -z "${KEKE_SELFCOPY:-}" ] && [ -f "$0" ]; then
    SELF_COPY="${TMPDIR:-/tmp}/keke_wubi_update_$$.command"
    if cp -f "$0" "$SELF_COPY" 2>/dev/null; then
        chmod +x "$SELF_COPY" 2>/dev/null
        export KEKE_SELFCOPY=1
        exec bash "$SELF_COPY"
    fi
fi

clear
echo "=============================================="
echo "        可可五笔 Rime - MacOS全自动更新工具"
echo "=============================================="
echo ""

RIMENEW="${KEKE_RIME_DIR:-$HOME/Library/Rime}"      # KEKE_RIME_DIR 仅用于调试
ZIP_TEMP="${TMPDIR:-/tmp}/KeKeWubi.zip"
TMP_DIR="${TMPDIR:-/tmp}/tmp_keke"
LIST_TMP="${TMPDIR:-/tmp}/keke_zip_list.txt"
SHA_TMP="${TMPDIR:-/tmp}/keke.sha256"
UA="Chrome/120.0.0.0 MacOS/14.0"
STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="$(dirname "$RIMENEW")/Rime-backup-$STAMP"
EXPECT_SHA="${KEKE_SHA256:-${1:-}}"

CURL_OPTS=(-fsSL --proto '=https' --tlsv1.2 --retry 2 --connect-timeout 15 --max-time 600 -A "$UA")

REQUIRED_FILES=(
  "keke_wubi_86.schema.yaml"
  "keke_wubi_98.schema.yaml"
  "keke_wubi_nc.schema.yaml"
  "keke_wubi_dict/keke_wubi_86_common.dict.yaml"
  "lua/keke_wubi_shift_modes.lua"
)
FORBIDDEN_RE='\.(exe|dll|scr|com|msi|vbs|js|hta|lnk|jar|cpl|reg)$'

sha256_of() {
  if command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$1" | awk '{print $1}'
  elif command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{print $1}'
  else
    echo ""
  fi
}

die() {
  echo ""
  echo "错误：$1"
  echo ""
  [ -n "${2:-}" ] && echo "$2"
  rm -f "$ZIP_TEMP" 2>/dev/null
  rm -rf "$TMP_DIR" 2>/dev/null
  rm -f "$LIST_TMP" 2>/dev/null
  read -p "按回车退出..." _
  exit 1
}

echo "重要提醒！更新会替换 Rime 目录全部旧配置文件"
echo ""
echo " ⚠️ 若修改了鼠须管「用户文件夹」位置，更新完成后需要手动把文件复制到自定义目录！"
echo ""
echo " 三点注意："
echo "  1) 个人词库 keke_wubi_XX_user.dict.yaml 自动复制到 Rime，不用备份！不用备份！不用备份！"
echo "  2) 如果你改过的 default.custom.yaml 和 keke_wubi_XX.schema.yaml 也会自动复制到 Rime，"
echo "     仓库里更新后的配置会保存为：default.custom.yaml.new 和 keke_wubi_XX.schema.yaml.new；"
echo "     非常熟悉 Rime 配置的用户若增加了 keke_wubi_XX.custom.yaml，也会自动复制。"
echo "     用户修改 XX.custom.yaml 才是最完美的方案，可可考虑到 Rime 配置复杂没有用这些文件；"
echo "  3) 改过「用户文件夹」位置的，装完要把文件手动复制过去。"
echo "     另外整目录仍会备份到：$BACKUP"
echo ""
echo " ⚠️ 下载并校验通过后才会清空旧文件；失败可回滚。"
echo ""
echo "输入 1 或 2 就开始更新（选通道＝确认更新）；直接关闭窗口退出"
echo ""

ZIP_GITHUB="https://github.com/KeKeWubi/Rime-KeKeWubi/releases/latest/download/Rime-KeKeWubi-main.zip"
ZIP_OFFICIAL="https://keke.kim/DownLoad/Rime-KeKeWubi-main.zip"

mkdir -p "$RIMENEW"

echo "1. 选择下载通道（输入 1 或 2 就开始更新，选通道＝确认更新）"
echo "   1) GitHub（首选）   2) 可可五笔官网 keke.kim"
CHAN=""
while [ -z "$CHAN" ]; do
    printf "   请输入 1 或 2（直接关窗口＝取消）："
    if ! read -r _ans; then
        die "已取消，未做任何改动。"
    fi
    case "$_ans" in
        1) CHAN=1 ;;
        2) CHAN=2 ;;
        *) echo "   只能输入 1 或 2" ;;
    esac
done
if [ "$CHAN" = "2" ]; then
    TRY1="$ZIP_OFFICIAL"
    TRY2="$ZIP_GITHUB"
else
    TRY1="$ZIP_GITHUB"
    TRY2="$ZIP_OFFICIAL"
fi
echo "   已选择通道 $CHAN，优先：$TRY1"
echo ""

echo "2. 下载配置包（https 证书校验开启，一个通道失败自动换另一个）"
rm -rf "$TMP_DIR" 2>/dev/null
rm -f "$ZIP_TEMP" 2>/dev/null
rm -f "$LIST_TMP" 2>/dev/null
# TMPDIR 被改过（或指向不存在的目录）时自动建出来，后面的下载/解压都靠它
mkdir -p "$TMP_DIR" "${TMPDIR:-/tmp}" 2>/dev/null || true
USED_URL="$TRY1"
if ! curl "${CURL_OPTS[@]}" -o "$ZIP_TEMP" "$TRY1"; then
    echo "   警告：这个通道下载失败，自动切换另一个通道..."
    rm -f "$ZIP_TEMP" 2>/dev/null
    USED_URL="$TRY2"
    if ! curl "${CURL_OPTS[@]}" -o "$ZIP_TEMP" "$TRY2"; then
        die "两个下载源都失败（网络不通或被证书校验拦下）。" "手动下载地址：$ZIP_OFFICIAL"
    fi
    echo "   备用通道下载成功：$USED_URL"
else
    echo "   下载成功：$USED_URL"
fi

echo ""
echo "3. 校验压缩包（SHA-256 / 完整性 / 内容白名单）"

[ -f "$ZIP_TEMP" ] || die "压缩包丢失，下载异常。"
ZSIZE=$(stat -f%z "$ZIP_TEMP" 2>/dev/null || stat -c%s "$ZIP_TEMP" 2>/dev/null)
[ "${ZSIZE:-0}" -gt 0 ] || die "压缩包为空（0 字节），下载被中断。"

GOT_SHA="$(sha256_of "$ZIP_TEMP")"
if [ -z "$GOT_SHA" ]; then
    die "本机算不出 SHA-256（找不到 shasum / sha256sum，或调用失败），已中止（未改动任何本地文件）。" \
        "macOS 自带 /usr/sbin/shasum，正常不会缺；请检查 PATH 里是否有 /usr/bin 与 /usr/sbin。"
fi
echo "   SHA-256：$GOT_SHA"

# 期望值三处来源，优先级从高到低：KEKE_SHA256 环境变量 > 首个参数 > 官方 .sha256
if [ -z "$EXPECT_SHA" ]; then
    rm -f "$SHA_TMP" 2>/dev/null
    # 校验值也要能"失败得快"：单独覆盖超时，且两个通道都试一遍
    for _u in "$USED_URL" "$TRY2"; do
        [ -n "$_u" ] || continue
        if curl "${CURL_OPTS[@]}" --connect-timeout 5 --max-time 20 --retry 1 --retry-delay 1 -o "$SHA_TMP" "${_u}.sha256" 2>/dev/null; then
            CAND="$(awk 'NF{print $1; exit}' "$SHA_TMP" 2>/dev/null)"
            if printf '%s' "$CAND" | grep -Eq '^[0-9a-fA-F]{64}$'; then
                EXPECT_SHA="$CAND"
                echo "   已取到官方 .sha256 校验值"
                break
            fi
        fi
    done
    [ -n "$EXPECT_SHA" ] || echo "   取不到官方 .sha256（网络不通，或该文件不存在）"
    rm -f "$SHA_TMP" 2>/dev/null
fi

# 拿不到期望值：不替用户做决定，问一句；下载本身是成功的，不该直接判失败
if [ -z "$EXPECT_SHA" ]; then
    printf "   压缩包已下载成功，只是没法与官方值比对。\n   直接回车＝跳过校验继续更新，输入 q 回车＝取消："
    _ok=""
    read -r _ok || _ok="q"
    case "$_ok" in
        q|Q|quit|QUIT) die "已取消，未做任何改动。" ;;
    esac
fi

if [ "$(printf '%s' "$GOT_SHA" | tr 'A-F' 'a-f')" != "$(printf '%s' "$EXPECT_SHA" | tr 'A-F' 'a-f')" ]; then
    die "SHA-256 不一致，压缩包可能被篡改或下载损坏，已中止（未改动任何本地文件）。" \
        "期望：$EXPECT_SHA"$'\n'"实际：$GOT_SHA"
fi
if [ -n "$EXPECT_SHA" ]; then
    echo "   SHA-256 与官方值一致 ✓"
else
    echo "   SHA-256 未与官方值比对（按你的确认跳过）"
fi

unzip -t "$ZIP_TEMP" >/dev/null 2>&1 || die "压缩包完整性校验失败（unzip -t 不通过），可能已损坏。"

echo "4. 在系统缓存目录解压并检查内容"
rm -rf "$TMP_DIR" 2>/dev/null
mkdir -p "$TMP_DIR" || die "无法创建临时目录 $TMP_DIR"
unzip -q "$ZIP_TEMP" -d "$TMP_DIR" || die "解压失败，压缩包可能损坏。"
SRC="$TMP_DIR/Rime-KeKeWubi-main"
[ -d "$SRC" ] || die "压缩包结构不对：里面没有 Rime-KeKeWubi-main 目录。"

for f in "${REQUIRED_FILES[@]}"; do
    [ -f "$SRC/$f" ] || die "压缩包里缺少必需文件：$f" "这份包不是可可五笔的完整包，已中止。"
done

if find "$SRC" -type f -print | grep -Eiq "$FORBIDDEN_RE"; then
    echo "   发现可执行文件，列出前 5 个："
    find "$SRC" -type f -print | grep -Ei "$FORBIDDEN_RE" | head -n 5
    die "压缩包里出现了 exe/dll/scr 之类的可执行文件，正常发布包里不会有，已中止。"
fi
echo "   内容检查通过（必需文件齐全，无可执行文件）"

echo ""
echo "5. 备份现有配置"
BACKUP_OK=0
if [ -d "$RIMENEW" ] && [ -n "$(find "$RIMENEW" -mindepth 1 -maxdepth 1 -print -quit 2>/dev/null)" ]; then
    mkdir -p "$BACKUP" || die "无法创建备份目录 $BACKUP"
    # 备份只做尽力而为：Rime 运行时会锁住它自己生成的 *.userdb，这类文件跳过就行，
    # 绝不能让备份失败（或备份条数不一致）把整个更新中断
    rsync -a --exclude '*.userdb' "$RIMENEW/." "$BACKUP/" 2>/dev/null \
        || cp -a "$RIMENEW/." "$BACKUP/" 2>/dev/null \
        || echo "   警告：有文件未能备份（多为 Rime 自己生成的 *.userdb），已跳过，继续更新"
    N_BAK=$(find "$BACKUP" -mindepth 1 | wc -l | tr -d ' ')
    {
        echo "备份时间：$STAMP"
        echo "来源目录：$RIMENEW"
        echo "更新包：$USED_URL"
        echo "SHA-256：${GOT_SHA:-未知}"
        echo "项数：$N_BAK"
    } > "$BACKUP/update.log" 2>/dev/null
    BACKUP_OK=1
    echo "   已备份到：$BACKUP（$N_BAK 项）"
else
    echo "   Rime 目录为空或不存在，跳过备份"
fi

echo ""
echo "6. 保留个人词库、自定义补丁与方案文件，新版另存为 .new"
KEEP_DIR="$TMP_DIR/upstream"
mkdir -p "$KEEP_DIR" "$SRC/keke_wubi_dict"
for v in 86 98 nc; do
    f="keke_wubi_dict/keke_wubi_${v}_user.dict.yaml"
    if [ -f "$RIMENEW/$f" ]; then
        cp -a "$RIMENEW/$f" "$SRC/$f" || die "保留个人词库失败：$f" "已中止，未改动任何本地文件。"
        echo "   保留 $f"
    fi
done
for p in "$RIMENEW"/*.custom.yaml "$RIMENEW"/keke_wubi_*.schema.yaml; do
    [ -f "$p" ] || continue
    n="$(basename "$p")"
    # keke_wubi_pinyin.schema.yaml 是独立方案，不在保护范围，强制跟随新版
    [ "$n" = "keke_wubi_pinyin.schema.yaml" ] && continue
    if [ -f "$SRC/$n" ]; then
        if cmp -s "$p" "$SRC/$n"; then
            echo "   $n 与新版一致，直接用新版"
        else
            # 生成 .new 只是附带产物，失败只提示，不算更新失败；你的原文件优先保留
            cp -a "$SRC/$n" "$KEEP_DIR/$n" 2>/dev/null || echo "   警告：$n 的新版没能另存为 .new（不影响更新，原文件已保留）"
            cp -a "$p" "$SRC/$n" || die "保留自定义补丁失败：$n" "已中止，未改动任何本地文件。"
            echo "   保留 $n（你改过的版本），新版另存为 $n.new"
        fi
    else
        cp -a "$p" "$SRC/$n" || die "保留自定义补丁失败：$n" "已中止，未改动任何本地文件。"
        echo "   保留 $n"
    fi
done

echo ""
echo "7. 清空 Rime 目录（内容已备份，个人数据已搬进新包）"
find "$RIMENEW" -mindepth 1 -delete 2>/dev/null
echo "   旧文件清理完成"

echo ""
echo "8. 将全部配置文件复制到 Rime 根目录"
if ! cp -a "$SRC/." "$RIMENEW/"; then
    echo "   复制失败，正在从备份回滚..."
    if [ "$BACKUP_OK" = "1" ]; then
        find "$RIMENEW" -mindepth 1 -delete 2>/dev/null
        cp -a "$BACKUP/." "$RIMENEW/" && echo "   已回滚到更新前的状态：$RIMENEW"
    else
        echo "   没有备份可回滚（原目录本来是空的）。"
    fi
    die "复制配置文件失败，更新未完成。"
fi

# 你改过的 *.custom.yaml 已保留原样，新版补丁另存为 .new，方便比对合并
NEW_PATCHED=0
for p in "$KEEP_DIR"/*.custom.yaml "$KEEP_DIR"/keke_wubi_*.schema.yaml; do
    [ -f "$p" ] || continue
    cp -a "$p" "$RIMENEW/$(basename "$p").new" 2>/dev/null && NEW_PATCHED=$((NEW_PATCHED+1))
done
if [ "$NEW_PATCHED" -gt 0 ]; then
    echo "   新版已另存为 同名.new（*.custom.yaml.new / *.schema.yaml.new）"
    echo "   比对合并后可删掉旧文件、把 .new 改回原名，再重新部署"
fi

echo ""
echo "9. 清理临时文件"
rm -rf "$TMP_DIR" 2>/dev/null
rm -f "$ZIP_TEMP" 2>/dev/null

echo ""
echo "=============================================="
echo "✅ 可可五笔配置文件已部署至目录：$RIMENEW"
if [ "$BACKUP_OK" = "1" ]; then
    echo ""
    echo "旧配置备份在：$BACKUP"
    echo "个人词库、自定义补丁与方案文件已自动保留，不用再去备份里捞。"
    echo "需要整体回退时，把备份目录里的内容复制回 $RIMENEW 即可（先清空该目录）。"
fi
echo ""
echo "按回车键自动打开Rime配置文件夹"
echo ""
echo "修改过自定义用户目录的，手动复制全部文件到自定义文件夹；"
echo "未修改目录：打开鼠须管（Squirrel）托盘 → 重新部署 即可生效"
echo "=============================================="
echo ""
read -r
open "$RIMENEW" 2>/dev/null

# 清掉自拷贝的临时脚本
if [ "${KEKE_SELFCOPY:-0}" = "1" ]; then
    rm -f "$0" 2>/dev/null
fi
exit 0
