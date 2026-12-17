-- keke_en_dict.lua
local M = {}

local DICT_NAME = "english_words.txt"
local CAP = 200            -- 单次最多返回的候选数（够翻很多页，也避免长列表卡顿）
local CHUNK = 8192         -- 加载时每多少行合并一次，控制内存峰值

local dict = nil           -- { blob = 小写串, raw = 原词串, buckets = { [字母] = {偏移...} } }

-- 按最近一次 input 缓存只读结果，避免同一次组字内重复扫词表
local cache_input = nil
local cache_result = nil

local str_find = string.find
local str_sub  = string.sub

local function search_dirs()
  local dirs = {}
  local ok, api = pcall(function() return rime_api end)
  if ok and api then
    pcall(function()
      if api.get_user_data_dir then dirs[#dirs + 1] = api:get_user_data_dir() end
    end)
    pcall(function()
      if api.get_shared_data_dir then dirs[#dirs + 1] = api:get_shared_data_dir() end
    end)
  end
  return dirs
end

local function read_dict(d, path)
  local fh = io.open(path, "r")
  if not fh then return false end

  local raw_parts, low_parts = {}, {}
  local raw_chunks, low_chunks = {}, {}
  local pending = 0
  local buckets = {}
  local off = 0
  local first = true

  for line in fh:lines() do
    local word = line:match("^%s*(.-)%s*$")          -- 去首尾空白
    if first then
      first = false
      word = word:gsub("^\239\187\191", "")          -- 去掉 UTF-8 BOM
    end
    if word ~= "" and word:match("^[%a'%-]+$") then
      local low = word:lower()
      local k = str_sub(low, 1, 1)
      local list = buckets[k]
      if not list then list = {}; buckets[k] = list end
      list[#list + 1] = off + 1     -- 记 1 基位置，直接喂给 string.find/sub

      raw_parts[#raw_parts + 1] = word
      raw_parts[#raw_parts + 1] = "\n"
      low_parts[#low_parts + 1] = low
      low_parts[#low_parts + 1] = "\n"

      off = off + #word + 1
      pending = pending + 1
      if pending >= CHUNK then
        raw_chunks[#raw_chunks + 1] = table.concat(raw_parts)
        low_chunks[#low_chunks + 1] = table.concat(low_parts)
        raw_parts, low_parts = {}, {}
        pending = 0
      end
    end
  end
  fh:close()

  if pending > 0 then
    raw_chunks[#raw_chunks + 1] = table.concat(raw_parts)
    low_chunks[#low_chunks + 1] = table.concat(low_parts)
  end

  d.raw = table.concat(raw_chunks)
  d.blob = table.concat(low_chunks)
  d.buckets = buckets
  -- 收一次 GC，让 Lua 把空闲页还给系统
  collectgarbage("collect")
  return true
end

-- 加载词典（只读一次，之后走缓存）
function M.load()
  if dict then return dict end
  local d = {}
  dict = d                     -- 先占位，避免加载失败时反复重试
  for _, dir in ipairs(search_dirs()) do
    if read_dict(d, dir .. "/keke_wubi_dict/" .. DICT_NAME) then return d end
    if read_dict(d, dir .. "/global/" .. DICT_NAME) then return d end
    if read_dict(d, dir .. "/" .. DICT_NAME) then return d end
    if read_dict(d, dir .. "/lua/" .. DICT_NAME) then return d end
  end
  return d
end

-- 处理器/翻译器共用同一上限
M.CAP = CAP

-- 释放词典（退出英文提示模式时调用；下次 words() 会自动重新加载）
function M.unload()
  if dict == nil then return end
  dict = nil
  cache_input, cache_result = nil, nil   -- 词典都释放了，缓存不能留

  collectgarbage("collect")
end

-- 查询候选：返回数组（可能为空表）。精确命中排最前，其后是前缀匹配。
function M.words(input)
  if type(input) ~= "string" or input == "" then return {} end
  if not input:match("^[%a'%-]+$") then return {} end
  if input == cache_input and cache_result then return cache_result end

  local d = M.load()
  local blob, raw = d.blob, d.raw
  local buckets = d.buckets
  if not blob or not buckets then return {} end

  local li = input:lower()
  local offs = buckets[str_sub(li, 1, 1)]
  if not offs then return {} end

  local all_lower = (input == li)
  local all_upper = (input == input:upper())
  local li_len = #li

  local res, seen = {}, {}
  local n = 0
  local same, ci, pre = {}, {}, {}      -- 三轮：形态一致 / 其它精确 / 前缀

  for i = 1, #offs do
    local off = offs[i]
    local e = str_find(blob, "\n", off, true)
    local low = str_sub(blob, off, e - 1)
    if low == li then
      local orig = str_sub(raw, off, e - 1)
      if orig == input then same[#same + 1] = orig else ci[#ci + 1] = orig end
    elseif str_sub(low, 1, li_len) == li then
      pre[#pre + 1] = str_sub(raw, off, e - 1)
    end
  end

  local function push(word)
    local text
    if all_lower then text = word
    elseif all_upper then text = word:upper()
    else text = str_sub(word, 1, 1):upper() .. str_sub(word, 2) end
    if seen[text] then return true end
    seen[text] = true
    n = n + 1
    res[n] = text
    return n < CAP
  end

  local capped = false
  for _, w in ipairs(same) do if not push(w) then capped = true; break end end
  if not capped then
    for _, w in ipairs(ci) do if not push(w) then capped = true; break end end
  end
  if not capped then
    for _, w in ipairs(pre) do if not push(w) then break end end
  end

  cache_input, cache_result = input, res
  return res
end

return M
