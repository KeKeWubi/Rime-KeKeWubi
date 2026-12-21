-- 可可五笔 · 分号临时英文（纯直通 / 不查词典/人民币大写）
-- keke_wubi_semicolon_en.lua —— lua_processor，需放在 processors 最顶部
-- 中文态空输入按 ; 进入，字母数字原样累积，Enter 整串上屏并回中文；连按两下分号出全角「；」
-- 状态用 option「keke_semi_en」，在 schema 的 switches 里声明；全程 pcall 包裹

local kRejected = 0   -- 中断处理链（本脚本基本不用）
local kAccepted = 1   -- 消费按键
local kNoop     = 2   -- 交给下一个处理器

local KEY_SEMICOLON = 0x3b    -- ';'
local KEY_SPACE     = 0x20
local KEY_ESCAPE    = 0x1b
local KEY_RETURN    = 0x0d
local KEY_BACKSPACE = 0x08

local OPT_SEMI   = "keke_semi_en"       -- 分号临时英文态标记（schema 里有同名 switch）
local OPT_HINT   = "keke_en_hint"       -- 右 Shift 英文提示模式标记（本模式不再使用，只做清理）
local OPT_LETTER = "keke_letter_mode"   -- 英文直通模式（互斥）

-- 人民币大写库（纯函数，不在 schema 注册）；文件缺失或版本不对时 rmb 分支自动关闭
local RMB_OK, RMB = pcall(require, "keke_wubi_rmb")
if not (RMB_OK and type(RMB) == "table" and type(RMB.to_rmb) == "function") then RMB = nil end

-- Shift + 主键盘区符号的映射（US 布局，与各前端一致）
local SHIFTED = {
  ["1"] = "!", ["2"] = "@", ["3"] = "#", ["4"] = "$", ["5"] = "%",
  ["6"] = "^", ["7"] = "&", ["8"] = "*", ["9"] = "(", ["0"] = ")",
  ["-"] = "_", ["="] = "+", ["["] = "{", ["]"] = "}",
  ["\\"] = "|", [";"] = ":", ["'"] = "\"", [","] = "<",
  ["."] = ">", ["/"] = "?", ["`"] = "~",
}

local function set_opt(ctx, name, value)
  local ok, cur = pcall(function() return ctx:get_option(name) end)
  if ok and cur == value then return end
  pcall(function() ctx:set_option(name, value) end)
end

local function get_opt(ctx, name)
  local v = false
  pcall(function() v = ctx:get_option(name) == true end)
  return v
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

-- 追加一个字符
local function push_char(ctx, ch)
  local ok = pcall(function() ctx:push_input(ch) end)
  if not ok then
    local ok2 = pcall(function() ctx.input = get_input(ctx) .. ch end)
    if not ok2 then pcall(function() ctx:set_input(get_input(ctx) .. ch) end) end
  end
end

-- 删一个字符
local function pop_char(ctx)
  local ok = pcall(function() ctx:pop_input(1) end)
  if not ok then
    local s = get_input(ctx)
    pcall(function() ctx.input = s:sub(1, -2) end)
  end
end

local function commit_text(env, text)
  pcall(function() env.engine:commit_text(text) end)
end

-- 退出模式后的内存兜底（释放可能残留的词表模块，做一次 GC）
local function release_en_memory()
  local d = rawget(_G, "keke_en_dict_module")
  if d and type(d.unload) == "function" then
    pcall(d.unload)
  else
    pcall(collectgarbage, "collect")
  end
end

local function enter_semi_en(ctx, env)
  clear_composition(ctx)
  set_opt(ctx, OPT_LETTER, false)
  set_opt(ctx, OPT_HINT, false)
  set_opt(ctx, "keke_rare_once", false)   -- 与 ` 引导生僻字互斥
  set_opt(ctx, OPT_SEMI, true)
  set_opt(ctx, "ascii_mode", true)
  if type(env) == "table" then env.page = 0 end
end

local function exit_semi_en(ctx, env)
  set_opt(ctx, OPT_SEMI, false)
  set_opt(ctx, OPT_HINT, false)
  set_opt(ctx, OPT_LETTER, false)
  set_opt(ctx, "ascii_mode", false)
  clear_composition(ctx)
  if type(env) == "table" then env.page = 0 end
  -- 下一拍再兜底确认中文态（个别前端会在 commit 后把 ascii_mode 同步回来）
  rawset(_G, "__keke_semi_need_cn", true)
  release_en_memory()
end

-- 兜底：退出后若仍停留英文态且无模式标记，强制拉回中文（只作用一次）
local function enforce_cn_after_exit(ctx)
  if not rawget(_G, "__keke_semi_need_cn") then return end
  rawset(_G, "__keke_semi_need_cn", nil)
  if get_opt(ctx, OPT_SEMI) or get_opt(ctx, OPT_HINT) or get_opt(ctx, OPT_LETTER) then return end
  if get_opt(ctx, "ascii_mode") then
    set_opt(ctx, "ascii_mode", false)
  end
end

-- 分号识别：keycode 0x3b，或 repr 命中 semicolon / ';'（兼容各前端）
local function is_semicolon(key, code)
  if code == KEY_SEMICOLON then return true end
  local ok, repr = pcall(function() return key:repr() end)
  if ok and type(repr) == "string" then
    if repr == "semicolon" or repr == ";" then return true end
  end
  return false
end

-- 控制键识别：兼容 X11 keysym 编码（部分前端上报 0xff0d / 0xff1b / 0xff08）
local function is_return(code)
  return code == KEY_RETURN or code == 0xff0d or code == 0xff8d   -- 主回车 / XK_Return / 小键盘回车
end
local function is_escape(code)
  return code == KEY_ESCAPE or code == 0xff1b
end
local function is_backspace(code)
  return code == KEY_BACKSPACE or code == 0xff08
end

-- 可打印键转成累积字符；不可打印键返回 nil 交回处理链
local function direct_char(key, code)
  local shifted = false
  pcall(function() shifted = key:shift() == true end)
  if code == KEY_SPACE then return " " end
  -- 小键盘：XK_KP_0..XK_KP_9 = 0xffb0..0xffb9，XK_KP_Decimal = 0xffae
  -- 必须在本处理器里消化，不能靠 key_binder 中转：分号态 ascii_mode=true 且组字为空，
  -- librime 的 ascii_composer 会先 return kRejected 掐断整条处理器链。
  if code >= 0xffb0 and code <= 0xffb9 then
    return string.char(0x30 + (code - 0xffb0))
  end
  if code == 0xffae then return "." end          -- 小键盘小数点
  if code == 0xffac then return "." end          -- 少数前端上报名为 XK_KP_Separator
  if code >= 0x30 and code <= 0x39 then          -- 数字 0-9：累积，不再当选词键
    local ch = string.char(code)
    if shifted then
      local up = SHIFTED[ch]
      if up then return up end                   -- Shift+数字 = !@#$%^&*()
    end
    return ch
  end
  if code >= 0x41 and code <= 0x5a then          -- 少数前端把字母按大写码上报
    local ch = string.char(code)
    if not shifted then ch = ch:lower() end
    return ch
  end
  if code >= 0x21 and code <= 0x7e then
    local ch = string.char(code)
    if ch:match("%a") then                       -- 字母：Shift 保持大写
      if shifted then return ch:upper() end
      return ch:lower()
    end
    if shifted then
      local up = SHIFTED[ch]
      if up then return up end
    end
    return ch
  end
  return nil
end

-- ===== 人民币大写：分号态下第一个字符是数字，这一串就当金额 =====
-- 只吃数字和一个小数点；出现别的字符（第二个小数点、-、:、字母）自动退出，
-- 退回普通英文直通、原样累积。空格上屏大写，主键上的回车照旧上屏原数字。
local function rmb_mode(s)
  if not RMB or s == "" then return false end
  if not s:match("^%d") then return false end
  if not s:match("^[%d%.]+$") then return false end
  local _, dots = s:gsub("%.", "")
  return dots <= 1
end

local function rmb_text(s)
  if not RMB then return nil end
  local num = s
  if num:sub(-1) == "." then num = num:sub(1, -2) end
  if num == "" then return nil end
  local ok, t = pcall(RMB.to_rmb, num)
  if ok and type(t) == "string" and t ~= "" then return t end
  return nil
end

local function processor_impl(key, env)
  if type(key.release) ~= "function" then return kNoop end

  local ctx = env.engine.context
  local code = key.keycode
  local released = false
  pcall(function() released = key:release() == true end)

  -- 上一拍刚退出临时英文：兜底确认已回中文（防 commit 后 ascii_mode 被同步回来）
  pcall(enforce_cn_after_exit, ctx)

  -- Ctrl/Alt/Super 组合键：不参与临时英文逻辑
  local combo = false
  pcall(function() combo = key.ctrl() or key.alt() or key.super() end)
  if not combo then
    local m = 0
    pcall(function() m = key.modifier or 0 end)
    if type(m) == "number" then
      if m % 8 >= 4 then combo = true end                  -- Ctrl
      if math.floor(m / 8) % 2 == 1 then combo = true end  -- Alt
    end
  end
  if combo then return kNoop end

  local semi  = get_opt(ctx, OPT_SEMI)
  local ascii = get_opt(ctx, "ascii_mode")

  -- 状态自愈：semi 标记在但英文态已被外部退出
  if semi and not ascii then
    set_opt(ctx, OPT_SEMI, false)
    semi = false
  end

  if semi then
    -- ===== 已在临时英文态：只有回车才上屏，全程不查任何词典 =====
    if not released then
      local input = get_input(ctx)

      -- 分号：上屏中文全角「；」并退出
      if is_semicolon(key, code) then
        local text = input .. "；"
        exit_semi_en(ctx, env)      -- 先回中文再上屏，与上屏顺序保持一致
        commit_text(env, text)
        return kAccepted
      end

      -- Enter：整串上屏并回中文（唯一的上屏出口）
      -- 小键盘回车（XK_KP_Enter = 0xff8d）：按人民币大写上屏（打数字时手不用离开小键盘）
      -- 主回车（0xff0d / 0x0d）：照旧原样上屏
      if is_return(code) then
        if input == "" then
          exit_semi_en(ctx, env)
          return kNoop
        end
        local text = input
        if code == 0xff8d then
          text = rmb_text(input) or input     -- 非纯数字/大写库缺失时回落为原样
        end
        exit_semi_en(ctx, env)      -- 先回中文：清状态、清组字
        commit_text(env, text)      -- 再上屏，上屏这一刻已经是中文态
        return kAccepted
      end

      -- Esc：放弃退出
      if is_escape(code) then
        exit_semi_en(ctx, env)
        return kAccepted
      end

      -- 退格：自己删
      if is_backspace(code) then
        if input == "" then return kNoop end   -- 没在组字：交给应用删字
        pop_char(ctx)
        return kAccepted
      end

      -- 空格：rmb 态上屏大写；算不出（超过 48 位）就上屏原数字，绝不吞键
      if code == KEY_SPACE and rmb_mode(input) then
        local text = rmb_text(input) or input
        exit_semi_en(ctx, env)
        commit_text(env, text)
        return kAccepted
      end

      -- 空格 / 数字 / 标点 / 字母：全部截下来累积，上屏前不做任何收尾、不出候选
      local ch = direct_char(key, code)
      if ch then
        push_char(ctx, ch)
        return kAccepted
      end
    end
    -- 其余按键（方向键、Tab、F 键等）：交回处理链，不参与组字
    return kNoop
  end

  -- ===== 中文态 =====
  if released then return kNoop end

  -- 空输入、非英文态按分号进入（Shift+分号是冒号，放行）
  if is_semicolon(key, code) and get_input(ctx) == "" and not ascii then
    local shifted = false
    pcall(function() shifted = key:shift() == true end)
    if not shifted then
      enter_semi_en(ctx, env)
      return kAccepted
    end
  end

  return kNoop
end

local function processor(key, env)
  local ok, result = pcall(processor_impl, key, env)
  if ok and result ~= nil then return result end
  return kNoop   -- 出错一律放行，绝不中断中文输入
end

return processor
