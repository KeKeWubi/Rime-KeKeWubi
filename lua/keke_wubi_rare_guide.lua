-- 可可五笔 · ` 键引导生僻字（一次性）
-- keke_wubi_rare_guide.lua —— lua_processor，需放在 ascii_composer 之前
-- 状态用 option「keke_rare_once」，在 schema 的 switches 里声明；全程 pcall 包裹
-- 退出路径总览：
--   1) 上屏           → commit_notifier 里立即复位
--   2) Esc            → 清屏 + 复位 + 不输出
--   3) Backspace      → 只删字，不复位；删空了才复位（删字仍由 editor 处理）
--   4) 空输入连按 ``   → 复位 + 输出全角「｀」
--   5) 空输入空格/回车 → 复位（键不吞，交给后续处理）
--   6) 上屏后再按首键  → 自愈兜底（notifier 不可用时也不会误过滤）

local kRejected = 0   -- 中断处理链（本脚本不用）
local kAccepted = 1   -- 消费按键
local kNoop     = 2   -- 交给下一个处理器

local KEY_GRAVE     = 0x60
local KC_ESCAPE     = 0xff1b   -- XK_Escape（真实 Esc 键码）
local KEY_ASCII_ESC = 0x1b     -- 少数前端可能直接送 ASCII ESC，一并认
local KC_BACKSPACE  = 0xff08   -- XK_BackSpace
local KEY_SPACE     = 0x20
local KEY_CR        = 0x0d     -- ASCII CR，少数前端会送
local KC_RETURN     = 0xff0d   -- XK_Return（主回车键的真实键码）
local KC_KP_ENTER   = 0xff8d   -- XK_KP_Enter（小键盘回车）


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

local function repr_of(key)
  local ok, r = pcall(function() return key:repr() end)
  if ok and type(r) == "string" then return r end
  return ""
end

-- 反引号识别：keycode 0x60，或 repr 命中 grave / `；不认 ~（Shift+grave 已放行）
local function is_grave(key, code, repr)
  if code == KEY_GRAVE then return true end
  return repr == "grave" or repr == "`"
end

local function is_escape(code, repr)
  return code == KC_ESCAPE or code == KEY_ASCII_ESC or repr == "Escape"
end

local function is_backspace(code, repr)
  return code == KC_BACKSPACE or repr == "BackSpace" or repr == "Backspace"
end

local function is_return(code, repr)
  return code == KEY_CR or code == KC_RETURN or code == KC_KP_ENTER
      or repr == "Return" or repr == "KP_Enter"
end

local M = {}

local function ensure_commit_notifier(env)
  if env.__rare_commit_conn then return end
  local ctx = nil
  pcall(function() ctx = env.engine and env.engine.context end)
  if not ctx then return end
  local has = false
  pcall(function() has = (ctx.commit_notifier ~= nil) end)
  if not has then return end
  local ok, conn = pcall(function()
    return ctx.commit_notifier:connect(function(c)
      local okr, rare = pcall(function() return c:get_option(OPT_RARE) == true end)
      if okr and rare then
        set_opt(c, OPT_RARE, false)
      end
      env.__rare_guide_last_input = ""
      env.__rare_dbl = false
    end)
  end)
  if ok and conn then
    env.__rare_commit_conn = conn
  end
end

-- 退出引导态：复位 option + 清掉双击标记与上屏追踪
local function exit_rare(env, ctx)
  set_opt(ctx, OPT_RARE, false)
  env.__rare_guide_last_input = ""
  env.__rare_dbl = false
end

function M.init(env)
  env.__rare_guide_last_input = ""
  env.__rare_dbl = false
  pcall(ensure_commit_notifier, env)
end

function M.fini(env)
  if env.__rare_commit_conn then
    pcall(function() env.__rare_commit_conn:disconnect() end)
    env.__rare_commit_conn = nil
  end
end

function M.func(key, env)
  local ok, ret = pcall(function()
    -- 忽略按键释放事件，避免一次按下被处理两次
    local okr, released = pcall(function() return key:release() end)
    if okr and released then return kNoop end

    ensure_commit_notifier(env)
    local ctx = env.engine.context
    local code = key.keycode
    local repr = repr_of(key)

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

    -- 上屏/取消检测（兜底自愈）：组字结束后 input 由非空变空，说明上一轮已经上屏或取消。
    -- 正常情况下 commit_notifier 已经复位，这里只兜底 notifier 不可用的前端。
    if rare and last ~= "" and input == "" then
      exit_rare(env, ctx)
      rare = false
    end

    -- 反引号：第一次置位引导生僻字；空输入且中间没夹过别的键时再按一次 -> 上屏全角「｀」并退出。
    -- 中文态的 ` 已被本脚本拿去做引导键，全角反引号只有这条路能打出来。
    -- 组字中按 ` 仍是清空残留并翻转引导态，不输出字符。
    if is_grave(key, code, repr) then
      local had_input = (input ~= "")
      if had_input then clear_composition(ctx) end
      if rare then
        local dbl = env.__rare_dbl == true
        exit_rare(env, ctx)
        if not had_input and dbl then
          commit_text(env, "｀")            -- 连按两下 `` -> 中文全角反引号
        end
      else
        set_opt(ctx, OPT_RARE, true)
        env.__rare_dbl = true              -- 只有紧接着的第二个 ` 才算双击
        env.__rare_guide_last_input = ""
      end
      return kAccepted                     -- 吞掉 `，不进编码
    end

    -- Esc：清屏 + 退出，不输出任何字符（键继续往下传，由 editor 清组字）
    if is_escape(code, repr) then
      if rare then exit_rare(env, ctx) end
      env.__rare_dbl = false
      return kNoop
    end

    -- Backspace：只删字，不退出引导态（删字仍交给 editor）
    if is_backspace(code, repr) then
      if rare and #input <= 1 then exit_rare(env, ctx) end   -- 删空了才复位
      env.__rare_dbl = false
      -- 记下「删完之后」的组字串，别让上屏自愈把一按退格误判成已上屏
      env.__rare_guide_last_input = (#input > 1) and input:sub(1, -2) or ""
      return kNoop
    end

    -- 空输入下的空格/回车：取消引导，键不吞
    -- 注意：真实回车键码是 XK_Return = 0xff0d，不是 ASCII 的 0x0d，两种都认
    if code == KEY_SPACE or is_return(code, repr) then
      if input == "" then
        if rare then exit_rare(env, ctx) end
        env.__rare_dbl = false
        return kNoop
      end
      env.__rare_dbl = false
      env.__rare_guide_last_input = input
      return kNoop
    end

    -- 其它任何键（字母等）都让双击失效
    env.__rare_dbl = false
    env.__rare_guide_last_input = input
    return kNoop
  end)
  if not ok then return kNoop end   -- 任何异常都静默放行，绝不影响中文输入
  return ret or kNoop
end

return M
