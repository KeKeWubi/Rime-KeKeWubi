-- keke_wubi_fuzzy_z.lua

local str_sub   = string.sub
local str_find  = string.find
local str_match = string.match
local str_rep   = string.rep
local str_char  = string.char
local str_gsub  = string.gsub
local str_unpack = string.unpack
local utf8_len  = utf8.len
local io_open   = io.open
local ipairs    = ipairs
local floor     = math.floor
local table_insert = table.insert
local table_sort   = table.sort

-- 单次最多展开的编码数 / 候选上限（可按机器性能调大调小）
local MAX_CODES   = 800
local MAX_MATCHES = 150

local M = {}


local function user_dir()
  local ok, api = pcall(function() return rime_api end)
  if ok and api and api.get_user_data_dir then
    local ok2, d = pcall(function() return api:get_user_data_dir() end)
    if ok2 and d and d ~= "" then return d end
  end
  return ""
end

local function shared_dir()
  local ok, api = pcall(function() return rime_api end)
  if ok and api and api.get_shared_data_dir then
    local ok2, d = pcall(function() return api:get_shared_data_dir() end)
    if ok2 and d and d ~= "" then return d end
  end
  return ""
end

local function make_paths(name)
  local sep = package.config:sub(1, 1)
  local ud, sd = user_dir(), shared_dir()
  local p = {}
  if ud ~= "" then
    p[#p + 1] = ud .. sep .. name
    p[#p + 1] = ud .. sep .. "lua" .. sep .. name
  end
  if sd ~= "" then
    p[#p + 1] = sd .. sep .. name
    p[#p + 1] = sd .. sep .. "lua" .. sep .. name
  end
  p[#p + 1] = name
  return p
end

local function open_first(name, mode)
  for _, path in ipairs(make_paths(name)) do
    local f = io_open(path, mode or "r")
    if f then return f end
  end
  return nil
end

-- 签名算法（全字节覆盖，与 tools/gen_fuzzy_idx.py、gen_fuzzy_idx.ps1、check_build.py 完全一致）：
local SIG_CHUNK = 65536

local function update_dict_sig(h, name)
  local f = open_first(name .. ".dict.yaml", "rb")
  if not f then return nil end
  local ok, sz = pcall(function() return f:seek("end") end)
  if not ok or type(sz) ~= "number" then
    f:close()
    return nil
  end
  h = (h * 131 + sz) & 0xFFFFFFFF
  pcall(function() f:seek("set", 0) end)
  local carry = ""        -- 上一块剩下的 0~3 字节，接到下一块前面
  local remain = sz
  while remain > 0 do
    local want = SIG_CHUNK
    if remain < want then want = remain end
    local okr, chunk = pcall(function() return f:read(want) end)
    if not okr or type(chunk) ~= "string" or #chunk == 0 then break end
    remain = remain - #chunk
    local buf = carry .. chunk
    local nb = #buf
    local nfull = nb - (nb % 4)
    local i = 1
    local last16 = nfull - 15
    while i <= last16 do
      local a, b, c, d = str_unpack("<I4I4I4I4", buf, i)
      h = (h * 131 + a) & 0xFFFFFFFF
      h = (h * 131 + b) & 0xFFFFFFFF
      h = (h * 131 + c) & 0xFFFFFFFF
      h = (h * 131 + d) & 0xFFFFFFFF
      i = i + 16
    end
    while i <= nfull do
      local w = str_unpack("<I4", buf, i)
      h = (h * 131 + w) & 0xFFFFFFFF
      i = i + 4
    end
    carry = str_sub(buf, nfull + 1)
    buf = nil
  end
  f:close()
  -- 文件结尾不足 4 字节：右侧补 \0 凑成一个字（四个实现都按这个规则）
  if #carry > 0 then
    local w = str_unpack("<I4", carry .. str_rep("\0", 4 - #carry), 1)
    h = (h * 131 + w) & 0xFFFFFFFF
  end
  return h
end


-- 兜底全表按方案分组缓存，切方案时互不串词
-- （前向声明：load_idx 一旦发现索引可用，要把这份大表放掉）
local static_global_dicts = {}
local dict_already_loaded = false

-- 按方案缓存索引，三套方案分开存
-- [prefix] = { s = entries 串, data = 数据串, n = 条数, stamp = 文件指纹, checked = 上次复查时刻 }
-- 值为 false 表示上一次判定「不可用」
local idx_cache = {}
local idx_retry_at = {}      -- [prefix] = 下次允许重试的时间戳，仅缓存为 false 时用
local idx_retry_cnt = {}     -- [prefix] = 连续失败次数，用于退避（避免每次按键都重读索引）
local IDX_RECHECK_SEC = 5    -- 复查节流：最多每 5 秒看一眼 idx 文件，不增加每次按键的开销

-- 验签结果缓存：全字节哈希很贵（2MB 词典 ≈ 几十毫秒），
-- 只要「索引头+索引大小+三本词典字节数」这条廉价指纹没变，就不再重算。
local sig_ok_stamp = nil

-- idx 文件指纹：头 24 字节（ver/n/sig/dlen）+ 文件大小。任一变化即视为被重建
local function idx_stamp(f)
  local okh, head = pcall(function() return f:read(24) end)
  local oks, size = pcall(function() return f:seek("end") end)
  if not okh or type(head) ~= "string" or #head < 24 then return nil end
  if not oks or type(size) ~= "number" then return nil end
  return head .. "|" .. tostring(size)
end

-- 只取指纹、不读全文件，供缓存命中的限频复查
local function probe_idx_stamp(prefix)
  local f = open_first("keke_fuzzy_z_" .. prefix .. ".idx", "rb")
  if not f then return nil end
  local st = idx_stamp(f)
  f:close()
  return st
end

-- 从 idx 里找 q 对应的 [first, last] 区间
local function find_range(s, n, q)
  local l, r = 1, n + 1
  while l < r do
    local mid = floor((l + r) / 2)
    if str_unpack("<I4", s, (mid - 1) * 8 + 1) < q then l = mid + 1 else r = mid end
  end
  local first = l
  if first > n then return first, first - 1 end
  l, r = first, n + 1
  while l < r do
    local mid = floor((l + r) / 2)
    if str_unpack("<I4", s, (mid - 1) * 8 + 1) <= q then l = mid + 1 else r = mid end
  end
  return first, l - 1
end

-- 词典字节数（只看大小，不读内容）：廉价指纹用
local function dict_size(name)
  local f = open_first(name .. ".dict.yaml", "rb")
  if not f then return nil end
  local ok, sz = pcall(function() return f:seek("end") end)
  f:close()
  if not ok or type(sz) ~= "number" then return nil end
  return sz
end

-- 上屏即释放：索引本体和兜底全表都是「用完就该走」的数据，
-- 留着只省下次一次读盘（约 3~5ms），代价是内存降不回去。
local function release_all(env, also_dict)
  local dirty = false
  for k, v in pairs(idx_cache) do          -- 只丢真数据，保留 false 标记（避免退避失效）
    if v then idx_cache[k] = nil; dirty = true end
  end
  -- 兜底全表默认不丢：那是索引不可用时唯一的检索手段，重建一次要 260ms。
  -- 只有明确关掉万能Z 时才连它一起放掉。
  if also_dict then
    if next(static_global_dicts) ~= nil then
      static_global_dicts = {}
      dirty = true
    end
    if env then
      if env.dict_map then env.dict_map = nil; dirty = true end
      env.loaded = false
    end
  end
  if env then env.scratch = nil end
  if dirty then collectgarbage("collect") end   -- step 一步只走一小截，只有 collect 才真还回去
end

local function load_idx(prefix, names)
  local now = os.time()
  local cached = idx_cache[prefix]

  if cached then
    -- 命中缓存：限频复查一次 idx 是否被重建或删掉，重建索引后不必重启输入法
    if now - (cached.checked or 0) >= IDX_RECHECK_SEC then
      cached.checked = now
      if probe_idx_stamp(prefix) ~= cached.stamp then
        idx_cache[prefix] = nil
        cached = nil
      end
    end
    if cached then return cached end
  elseif cached == false then
    -- 上次判定不可用：同样限频重试，补上 idx 或按新词库重建后能自己恢复
    if now < (idx_retry_at[prefix] or 0) then return nil end
    idx_cache[prefix] = nil
  end

  -- 失败退避：5 秒 → 30 秒 → 5 分钟，避免索引长期失配时每次按 z 都重读 1.4MB
  local function give_up()
    idx_cache[prefix] = false
    local c = (idx_retry_cnt[prefix] or 0) + 1
    idx_retry_cnt[prefix] = c
    local delay = IDX_RECHECK_SEC
    if c >= 4 then delay = 300 elseif c >= 2 then delay = 30 end
    idx_retry_at[prefix] = now + delay
    return nil
  end

  if type(str_unpack) ~= "function" then     -- Lua 5.2 及更早没有 pack
    idx_cache[prefix] = false
    idx_retry_at[prefix] = now + 3600        -- 环境问题，没必要频繁重试
    return nil
  end

  local f = open_first("keke_fuzzy_z_" .. prefix .. ".idx", "rb")
  if not f then return give_up() end

  -- 先只读 24 字节头：格式不对或长度不够就直接放弃，不把整个文件拉进内存
  local okh, head = pcall(function() return f:read(24) end)
  local oks, size = pcall(function() return f:seek("end") end)
  if not okh or type(head) ~= "string" or #head < 24 or str_sub(head, 1, 4) ~= "KKEZ"
     or not oks or type(size) ~= "number" then
    f:close()
    return give_up()
  end

  local ver, n, sig, dlen = str_unpack("<BxxxIII", head, 5)
  if ver ~= 1 or n < 1 or size < 24 + n * 8 + dlen then f:close(); return give_up() end

  -- 廉价指纹：索引头 + 索引大小 + 三本词典字节数。指纹没变就跳过全字节哈希。
  local stamp = head .. "|" .. tostring(size)
  local complete = true
  for _, name in ipairs(names) do
    local sz = dict_size(name)
    if not sz then complete = false; break end
    stamp = stamp .. "|" .. tostring(sz)
  end
  if not complete then f:close(); return give_up() end

  if sig_ok_stamp ~= stamp then
    -- 签名校验：词典变了旧索引即失效（只在指纹变化时跑一次）
    local s2 = 0
    for _, name in ipairs(names) do
      local nh = update_dict_sig(s2, name)
      if not nh then complete = false; break end
      s2 = nh
    end
    if not complete then f:close(); return give_up() end
    s2 = (s2 ~ n) & 0xFFFFFFFF
    if s2 ~= sig then f:close(); return give_up() end
    sig_ok_stamp = stamp
  end

  -- 分段读：entries / data 各自成串，不再整文件读成一个 blob（峰值少 1.4MB）
  pcall(function() f:seek("set", 24) end)
  local ok1, entries = pcall(function() return f:read(n * 8) end)
  local ok2, data = pcall(function() return f:read(dlen) end)
  f:close()
  if not ok1 or type(entries) ~= "string" or #entries ~= n * 8
     or not ok2 or type(data) ~= "string" or #data ~= dlen then
    return give_up()
  end

  local rec = {
    s = entries,
    data = data,
    n = n,
    stamp = head .. "|" .. tostring(size),   -- 复查用：只看索引本身
    checked = now,
  }
  idx_cache[prefix] = rec
  idx_retry_at[prefix] = nil
  idx_retry_cnt[prefix] = nil
  -- 索引可用了，之前为兜底加载的全表立刻放掉
  if static_global_dicts[prefix] ~= nil then
    static_global_dicts[prefix] = nil
    collectgarbage("collect")
  end
  return rec
end


-- 兜底全表按方案分组缓存（static_global_dicts / dict_already_loaded 已在上面声明）

local function is_single_char(str)
  if utf8 and utf8_len then return utf8_len(str) == 1 end
  local count = 0
  for _ in str:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
    count = count + 1
    if count > 1 then return false end
  end
  return count == 1
end

local function load_single_dict(dict_name, tier, dict_map)
  local f = open_first(dict_name .. ".dict.yaml", "r")
  if not f then return end
  local in_header = true
  local line, word, code
  for line in f:lines() do
    if in_header then
      if str_sub(line, 1, 3) == "..." then in_header = false end
    else
      if not str_find(line, "^%s*#") and not str_find(line, "^%s*$") then
        word, code = str_match(line, "^([^\t]+)\t([a-z]+)")
        if word and code and is_single_char(word) then
          local list = dict_map[code]
          if not list then list = {}; dict_map[code] = list end
          local exists = false
          for i = 1, #list, 2 do
            if list[i] == word then exists = true; break end
          end
          if not exists then
            table_insert(list, word)
            table_insert(list, tier)
          end
        end
      end
    end
  end
  f:close()
end

local function ensure_table_dict(env, prefix, names)
  local cached = static_global_dicts[prefix]
  if cached then
    env.dict_map = cached
    env.loaded = true
    return cached
  end
  if env.loaded and env.dict_map then return env.dict_map end

  local dict_map = {}
  for i, name in ipairs(names) do
    load_single_dict(name, i, dict_map)
  end
  static_global_dicts[prefix] = dict_map
  dict_already_loaded = true
  env.dict_map = dict_map
  env.loaded = true
  collectgarbage("collect")     -- 全表几十万条，必须整轮回收
  return dict_map
end


local function expand_z(pos_list, index, current_code, results)
  if #results >= MAX_CODES then return end
  if index > #pos_list then
    table_insert(results, current_code)
    return
  end
  local pos = pos_list[index]
  local prefix = str_sub(current_code, 1, pos - 1)
  local suffix = str_sub(current_code, pos + 1)
  for ascii = 97, 121 do -- a-y
    expand_z(pos_list, index + 1, prefix .. str_char(ascii) .. suffix, results)
    if #results >= MAX_CODES then break end
  end
end

local function get_expanded_codes(code_str)
  local pos_list = {}
  for i = 1, #code_str do
    if str_sub(code_str, i, i) == "z" then table_insert(pos_list, i) end
  end
  if #pos_list > 4 then return {} end
  local results = {}
  expand_z(pos_list, 1, code_str, results)
  return results
end

-- 编码 → 量化整数（len * 2^20 + 26 进制值）
local function q_of(code)
  local len = #code
  if len < 1 or len > 4 then return nil end
  local v = 0
  for i = 1, len do
    local b = str_find(code, "[a-z]", i)
    if b ~= i then return nil end
    v = v * 26 + (code:byte(i) - 97)
  end
  return len * 1048576 + v
end


-- ===== 临时生僻字（` 引导）：从第 1 码就按前缀展开生僻单字 =====
local RARE_PREFIX_LIMIT = 200   -- 单次最多给出的生僻候选数，防止一码展开上千条

local function prefix_value(code)
  local v = 0
  for i = 1, #code do
    local b = code:byte(i)
    if b < 97 or b > 122 then return nil end
    v = v * 26 + (b - 97)
  end
  return v
end

local function code_of(q)
  local len = floor(q / 1048576)
  local v = q % 1048576
  local t = {}
  for i = len, 1, -1 do
    t[i] = str_char(97 + v % 26)
    v = floor(v / 26)
  end
  return table.concat(t)
end

local function match_pattern(code, input)
  if #code < #input then return false end
  for i = 1, #input do
    local c = input:byte(i)
    if c ~= 122 and c ~= code:byte(i) then return false end   -- 122 = 'z'，万能z当任意字母
  end
  return true
end

local function yield_rare_prefix(input, seg, env)
  local idx = load_idx(env.dict_ver or "86", env.dict_names)
  if not idx then return end
  -- 万能z：z 当任意字母
  local zpos = str_find(input, "z")
  local lit = zpos and str_sub(input, 1, zpos - 1) or input
  local starts
  if lit == "" then
    starts = {}
    for b = 97, 121 do starts[#starts + 1] = str_char(b) end    -- a..y（码里没有 z）
  else
    starts = { lit }
  end
  local seen, n = {}, 0
  for _, pre in ipairs(starts) do
    local base = prefix_value(pre)
    if base then
      for len = math.max(#input, #pre), 4 do
        local scale = 26 ^ (len - #pre)
        local lo = len * 1048576 + base * scale
        local hi = lo + scale - 1
        local first = find_range(idx.s, idx.n, lo)     -- 只要 lower bound
        for i = first, idx.n do
          local q = str_unpack("<I4", idx.s, (i - 1) * 8 + 1)
          if q > hi then break end
          local _, off = str_unpack("<I4I4", idx.s, (i - 1) * 8 + 1)
          local wlen, tier = str_unpack("<BB", idx.data, off + 1)
          if tier == 3 then                            -- 3 = rare 词库
            local word = str_sub(idx.data, off + 3, off + 2 + wlen)
            if not seen[word] then
              local code = code_of(q)
              if match_pattern(code, input) then
                seen[word] = true
                n = n + 1
                yield(Candidate("table", seg.start, seg._end, word, "[" .. code .. "]"))
                if n >= RARE_PREFIX_LIMIT then return end
              end
            end
          end
        end
      end
    end
  end
end

-- 读 schema 配置判断当前方案
local function prepare(env)
  if env.dict_names then return end
  local prefix = "keke_wubi_86"
  pcall(function()
    local cfg = env.engine.schema.config
    local main_dict = cfg:get_string("translator/dictionary")
    if type(main_dict) == "string" and main_dict ~= "" then
      prefix = str_gsub(str_gsub(str_gsub(main_dict, "_common$", ""), "_system$", ""), "_rare$", "")
    end
  end)
  env.dict_prefix = prefix
  env.dict_ver = str_match(prefix, "keke_wubi_(%w+)$") or "86"
  -- 主词典在 Rime 根目录，其余词典在 keke_wubi_dict/ 子目录
  local sub = "keke_wubi_dict/" .. prefix .. "_"
  env.dict_names = {                 -- 层级序，与生成脚本算签名时一致
    sub .. "common",
    sub .. "system",
    sub .. "rare",
  }
  env.dict_tier_names = {            -- 词频层级序
    sub .. "common",
    sub .. "system",
    sub .. "rare",
  }
end

function M.init(env)
  env.loaded = false
  env.dict_map = nil
  -- 上屏即释放：挂一次 commit_notifier，上屏后把索引/兜底表丢掉并整轮回收。
  -- 代价只有下次按 z 重新读盘（约 3~5ms，验签结果还在，不重算哈希）。
  if env.__fz_commit_conn then return end
  pcall(function()
    local ctx = env.engine and env.engine.context
    if not ctx or not ctx.commit_notifier then return end
    env.__fz_commit_conn = ctx.commit_notifier:connect(function() release_all(env) end)
  end)
end

function M.fini(env)
  if env.__fz_commit_conn then
    pcall(function() env.__fz_commit_conn:disconnect() end)
    env.__fz_commit_conn = nil
  end
end


-- ===== 拼音串判定：区分「用户想打临时拼音」和「用户想用万能 Z」 =====
-- z 开头的串两边都抢：zwom 是拼音，zlwu 是五笔码（万能 Z → alwu → 苏）。
-- 规则：去掉首字母 z 后从左往右切音节，除最后一段允许「还没打完」，
-- 其余必须切成完整音节；切不开就当五笔码，把候选让给万能 Z。
local SYL = "a ai an ang ao ba bai ban bang bao bei ben beng bi bian biao bie bin bing bo bu ca cai can cang cao ce cen ceng cha chai chan chang chao che chen cheng chi chong chou chu chua chuai chuan chuang chui chun chuo ci cong cou cu cuan cui cun cuo da dai dan dang dao de dei den deng di dia dian diao die ding diu dong dou du duan dui dun duo e ei en eng er fa fan fang fei fen feng fo fou fu ga gai gan gang gao ge gei gen geng gong gou gu gua guai guan guang gui gun guo ha hai han hang hao he hei hen heng hong hou hu hua huai huan huang hui hun huo ji jia jian jiang jiao jie jin jing jiong jiu ju juan jue jun ka kai kan kang kao ke ken keng kong kou ku kua kuai kuan kuang kui kun kuo la lai lan lang lao le lei leng li lia lian liang liao lie lin ling liu long lou lu luan lue lun luo lv lve ma mai man mang mao me mei men meng mi mian miao mie min ming miu mo mou mu na nai nan nang nao ne nei nen neng ni nian niang niao nie nin ning niu nong nou nu nuan nue nuo nv nve o ou pa pai pan pang pao pei pen peng pi pian piao pie pin ping po pou pu qi qia qian qiang qiao qie qin qing qiong qiu qu quan que qun ran rang rao re ren reng ri rong rou ru rua ruan rui run ruo sa sai san sang sao se sen seng sha shai shan shang shao she shei shen sheng shi shou shu shua shuai shuan shuang shui shun shuo si song sou su suan sui sun suo ta tai tan tang tao te teng ti tian tiao tie ting tong tou tu tuan tui tun tuo wa wai wan wang wei wen weng wo wu xi xia xian xiang xiao xie xin xing xiong xiu xu xuan xue xun ya yan yang yao ye yi yin ying yo yong you yu yuan yue yun za zai zan zang zao ze zei zen zeng zha zhai zhan zhang zhao zhe zhei zhen zheng zhi zhong zhou zhu zhua zhuai zhuan zhuang zhui zhun zhuo zi zong zou zu zuan zui zun zuo"
local syl_set, syl_pre = {}, {}
for w in SYL:gmatch("%S+") do
  syl_set[w] = true
  for i = 1, #w - 1 do syl_pre[str_sub(w, 1, i)] = true end
end

local function looks_like_pinyin(s)
  local n = #s
  if n == 0 then return true end
  local function walk(i)
    if i > n then return true end
    for len = 1, 6 do
      local j = i + len - 1
      if j > n then break end
      if syl_set[str_sub(s, i, j)] and walk(j + 1) then return true end
    end
    -- 剩下的整段都算「还没打完的音节前缀」（如 wom 的 m）
    local rest = str_sub(s, i)
    if #rest <= 5 and syl_pre[rest] then return true end
    return false
  end
  return walk(1)
end

function M.func(input, seg, env)
  -- 临时拼音段（recognizer 的 ^z[a-z]+$，tag 为 keke_pinyin）默认归拼音翻译器管，
  -- 免得拼音菜单里混进五笔候选。但这个正则把 zlwu 这类「z + 五笔码」也一起吞了，
  -- 结果就是空码。所以只放行一种情况：z 打头、后面那串切不成拼音 —— 那用户要的
  -- 就是万能 Z。这时候选压到 8 条、注释加「万能Z ·」，排在拼音候选后面。
  local ok_tag, is_pinyin = pcall(function() return seg:has_tag("keke_pinyin") end)
  local pinyin_cap = nil
  if ok_tag and is_pinyin then
    if #input < 3 then return end                          -- zw 这种短串仍归拼音
    if looks_like_pinyin(str_sub(input, 2)) then return end -- wom/wo/ni… 是拼音，不抢
    pinyin_cap = 8
  end

  prepare(env)
  local context = env.engine.context
  -- 临时生僻字：1~2 码按前缀展开（不受 3 码补全门槛限制）；
  if context:get_option("keke_rare_once") and #input >= 1 and #input <= 4
     and (#input <= 2 or str_find(input, "z")) then
    return yield_rare_prefix(input, seg, env)
  end
  if not context:get_option("fuzzy_z") then
    -- 关掉万能Z：释放索引和兜底表
    release_all(env, true)
    return
  end
  -- 英文态不做模糊查询
  if context:get_option("ascii_mode") then return end
  if not str_find(input, "z") then return end
  if #input > 4 then return end

  -- 优先用二进制索引
  local use_idx = load_idx(env.dict_ver or "86", env.dict_names)
  local dict_map = nil
  if use_idx then
    -- 索引已可用：兜底全表彻底不用了，把 env 上的引用也断开（否则这份内存不会释放）
    if env.loaded or env.dict_map then
      env.dict_map = nil
      env.loaded = false
    end
  else
    dict_map = ensure_table_dict(env, env.dict_prefix, env.dict_tier_names)
    if not dict_map then return end
  end

  local input_len = #input
  local max_len = (input == "z") and 3 or 4

  -- 临时表挂 env 上跨按键复用，只清内容不重新分配
  local scratch = env.scratch
  if not scratch then
    scratch = { seen = {}, order = {}, mw = {}, mc = {}, mt = {}, me = {}, ml = {} }
    env.scratch = scratch
  end
  local seen, order = scratch.seen, scratch.order
  local mw, mc, mt, me, ml = scratch.mw, scratch.mc, scratch.mt, scratch.me, scratch.ml
  for k in pairs(seen) do seen[k] = nil end
  local nm = 0

  -- 按码长配额 + 常用层优先，让反查覆盖到多码常用字；带字母的查询不配额
  local maxm = pinyin_cap or MAX_MATCHES
  local span = max_len - input_len + 1
  local per_len = (input == "z") and math.ceil(maxm / span) or maxm
  local len_cnt = scratch.len_cnt
  if not len_cnt then len_cnt = {}; scratch.len_cnt = len_cnt end
  for k in pairs(len_cnt) do len_cnt[k] = nil end

  local function budget_full(l)
    return (len_cnt[l] or 0) >= per_len or nm >= maxm
  end

  -- 取一条编码下的候选；只收 tier 在 [lo, hi] 区间内的
  local function collect_code(code, len, lo, hi)
    if budget_full(len) then return end
    local sw = seen[code]
    if not sw then sw = {}; seen[code] = sw end
    if use_idx then
      local q = q_of(code)
      if not q then return end
      local first, last = find_range(use_idx.s, use_idx.n, q)
      for i = first, last do
        local _, off = str_unpack("<I4I4", use_idx.s, (i - 1) * 8 + 1)
        local wlen, tier = str_unpack("<BB", use_idx.data, off + 1)
        if tier >= lo and tier <= hi then
          local word = str_sub(use_idx.data, off + 3, off + 2 + wlen)
          if not sw[word] then
            sw[word] = true
            nm = nm + 1
            mw[nm], mc[nm], mt[nm] = word, code, tier
            me[nm], ml[nm] = (len == input_len), len
            len_cnt[len] = (len_cnt[len] or 0) + 1
            if budget_full(len) then return end
          end
        end
      end
    else
      local list = dict_map[code]
      if not list then return end
      for i = 1, #list, 2 do
        local word, tier = list[i], list[i + 1]
        if tier >= lo and tier <= hi and not sw[word] then
          sw[word] = true
          nm = nm + 1
          mw[nm], mc[nm], mt[nm] = word, code, tier
          me[nm], ml[nm] = (len == input_len), len
          len_cnt[len] = (len_cnt[len] or 0) + 1
          if budget_full(len) then return end
        end
      end
    end
  end

  local tier_passes = { { 1, 1 }, { 2, 3 } }
  for len = input_len, max_len do
    if nm >= maxm then break end
    if (len_cnt[len] or 0) < per_len then
      local codes = get_expanded_codes(input .. str_rep("z", len - input_len))
      for _, tr in ipairs(tier_passes) do
        if budget_full(len) then break end
        for _, code in ipairs(codes) do
          if budget_full(len) then break end
          collect_code(code, len, tr[1], tr[2])
        end
      end
    end
  end
  if nm == 0 then return end

  for i = nm + 1, #order do order[i] = nil end   -- 先截断，否则 sort 会排到上次的残留元素
  for i = 1, nm do order[i] = i end
  table_sort(order, function(a, b)
    if me[a] ~= me[b] then return me[a] end
    if mt[a] ~= mt[b] then return mt[a] < mt[b] end
    if ml[a] ~= ml[b] then return ml[a] < ml[b] end
    return mc[a] < mc[b]
  end)

  local prefix = (pinyin_cap and "万能Z · ") or ""
  for i = 1, nm do
    local k = order[i]
    yield(Candidate("table", seg.start, seg._end, mw[k], prefix .. "[" .. mc[k] .. "]"))
  end
  for i = nm + 1, #order do order[i] = nil end
  collectgarbage("step", 60)
end

return M
