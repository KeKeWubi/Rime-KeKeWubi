-- 可可五笔 英文提示模式翻译器
-- keke_wubi_english_hint.lua  （lua_translator）

local OPT_ENHINT = "keke_en_hint"
local DEFAULT_CAP = 200      -- 与 keke_en_dict.CAP 保持一致

-- 载入共享词典模块
local function load_dict_module()
  local cached = rawget(_G, "keke_en_dict_module")
  if type(cached) == "table" then return cached end
  local ok, mod = pcall(require, "keke_en_dict")
  if ok and type(mod) == "table" then
    _G.keke_en_dict_module = mod
    return mod
  end
  local dir
  pcall(function()
    if rime_api and rime_api.get_user_data_dir then dir = rime_api:get_user_data_dir() end
  end)
  if dir then
    local chunk = loadfile(dir .. "/lua/keke_en_dict.lua")
    if chunk then
      local ok2, mod2 = pcall(chunk)
      if ok2 and type(mod2) == "table" then
        _G.keke_en_dict_module = mod2
        return mod2
      end
    end
  end
  return nil
end

local dict = nil

-- 进入提示模式时预热词典
function _G.keke_en_preload()
  if not dict then dict = load_dict_module() end
  if dict then pcall(dict.load) end
end

local function translator(input, seg, env)
  if not seg or not env or not env.engine then return end

  local ok, on = pcall(function()
    return env.engine.context:get_option(OPT_ENHINT)
  end)
  if not ok or not on then return end
  -- 分号临时英文态不扫词表（纯直通敲网址/邮箱/路径）
  local ok_semi, semi = pcall(function()
    return env.engine.context:get_option("keke_semi_en")
  end)
  if ok_semi and semi then return end
  if type(input) ~= "string" or not input:match("^[%a'%-]+$") then return end

  if not dict then dict = load_dict_module() end
  if not dict then return end
  local ok2, words = pcall(dict.words, input)
  if not ok2 or type(words) ~= "table" or #words == 0 then return end

  local cap = dict.CAP or DEFAULT_CAP
  local n = #words
  if n > cap then n = cap end

  local from, to = 1, n

  -- 兼容不同 librime-lua 版本的 Segment 字段名
  local start_pos = seg._start or seg.start_pos or 0
  local end_pos = seg._end or seg.end_pos or (start_pos + #input)

  -- comment 留空，不显示多余标记

  for i = from, to do
    yield(Candidate("keke_en", start_pos, end_pos, words[i], ""))
  end
end

return translator
