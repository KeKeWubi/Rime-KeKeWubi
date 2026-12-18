-- 可可五笔 · ` 键引导生僻字（一次性）
-- keke_wubi_rare_guide.lua —— lua_processor，需放在 ascii_composer 之前
-- 按 ` 临时放行生僻字，上屏/Esc/再按一次恢复；空输入连按两下 `` 出全角「｀」
-- 状态用 option「keke_rare_once」，在 schema 的 switches 里声明；全程 pcall 包裹

local kRejected = 0   -- 中断处理链（本脚本不用）
local kAccepted = 1   -- 消费按键
local kNoop     = 2   -- 交给下一个处理器

local KEY_GRAVE  = 0x60
local KEY_ESCAPE = 0x1b
local KEY_SPACE  = 0x20
local KEY_RETURN = 0x0d

local OPT_RARE = "keke_rare_once"

local function set_opt(ctx, name, value)
  local ok, cur = pcall(function() return ctx:get_option(name) end)
  if ok and cur == value then return end
  pcall(function() ctx:set_option(name, value) end)
end

local function get_input(ctx)
  local s = ""
  pcall(function() s = ctx.input end)
  if type(s) ~= "string" then s = "" end
  return s
end

local function clear_composition(ctx)
  local ok = pcall(function() ctx:clear() end)
  if not ok then pcall(function() ctx.input = "" end) end
end

local function commit_text(env, text)
  pcall(function() env.engine:commit_text(text) end)
end

-- 反引号识别：keycode 0x60，或 repr 命中 grave / `；不认 ~（Shift+grave 已放行）
local function is_grave(key, code)
  if code == KEY_GRAVE then return true end
  local ok, repr = pcall(function() return key:repr() end)
  if ok and type(repr) == "string" then
    if repr == "grave" or repr == "`" then return true end
  end
  return false
end

local function processor(key, env)
  local ok, ret = pcall(function()
    -- 忽略按键释放事件，避免一次按下被处理两次
    local okr, released = pcall(function() return key:release() end)
    if okr and released then return kNoop end

    local ctx = env.engine.context
    local code = key.keycode

    -- Ctrl/Alt 组合放行：Ctrl+grave 是 switcher 切方案热键，绝不能吞
    local okc, ctrl = pcall(function() return key:ctrl() end)
    if okc and ctrl then return kNoop end
    local oka, alt = pcall(function() return key:alt() end)
    if oka and alt then return kNoop end
    -- Shift+grave 是波浪号 ~，属于正常标点，不能当生僻引导键吞掉
    local oks, shifted = pcall(function() return key:shift() end)
    if oks and shifted then return kNoop end

    -- ascii 模式下 ` 应正常上屏，不干预
    local oka2, ascii = pcall(function() return ctx:get_option("ascii_mode") end)
    if oka2 and ascii then return kNoop end

    local input = get_input(ctx)
    local rare = false
    pcall(function() rare = ctx:get_option(OPT_RARE) == true end)
    local last = env.__rare_guide_last_input or ""

    -- 上屏/取消检测，必须放在反引号处理之前：
    -- 组字结束后 input 由非空变空，说明上一轮已经上屏或取消，立刻退出临时生僻字；
    -- 否则"上屏后再按 `"会被当成连按两下，把全角「｀」打上屏。
    if rare and last ~= "" and input == "" then
      set_opt(ctx, OPT_RARE, false)
      rare = false
    end

    -- 反引号：第一次置位引导生僻字；空输入时再按一次 -> 上屏中文全角「｀」并退出。
    -- 中文态的 ` 已被本脚本拿去做引导键，全角反引号只有这条路能打出来。
    -- 组字中按 ` 仍是清空残留并翻转引导态，不输出字符。
    if is_grave(key, code) then
      local had_input = (input ~= "")
      if had_input then clear_composition(ctx) end
      if rare then
        set_opt(ctx, OPT_RARE, false)
        if not had_input then
          commit_text(env, "｀")            -- 连按两下 `` -> 中文全角反引号
        end
      else
        set_opt(ctx, OPT_RARE, true)
      end
      env.__rare_guide_last_input = ""
      return kAccepted                     -- 吞掉 `，不进编码
    end

    -- Esc / 空输入下的空格回车：立刻取消引导
    if code == KEY_ESCAPE or ((code == KEY_SPACE or code == KEY_RETURN) and input == "") then
      if rare then set_opt(ctx, OPT_RARE, false) end
      env.__rare_guide_last_input = ""
      return kNoop
    end

    env.__rare_guide_last_input = input
    return kNoop
  end)
  if not ok then return kNoop end   -- 任何异常都静默放行，绝不影响中文输入
  return ret or kNoop
end

return processor
