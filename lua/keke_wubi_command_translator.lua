-- 可可五笔 命令翻译器（help/conf/date/time/week 等）
local EN_MODE_OPTS = { "keke_semi_en", "keke_en_hint" }
local OPT_SEMI = "keke_semi_en"

-- 人民币大写库（纯函数）；分号态里只用来出一枚预览候选
local RMB_OK, RMB = pcall(require, "keke_wubi_rmb")
if not (RMB_OK and type(RMB) == "table" and type(RMB.to_rmb) == "function") then RMB = nil end

local function translator(input, seg, env)
  if env and env.engine then
    local ctx = env.engine.context
    local semi = false
    for _, opt in ipairs(EN_MODE_OPTS) do
      local ok, on = pcall(function() return ctx:get_option(opt) end)
      if ok and on then
        if opt == OPT_SEMI then semi = true else return end
      end
    end
    -- 分号临时英文里打的是纯数字：出一枚人民币大写候选做实时预览。
    -- 只做展示，上屏仍由 keke_wubi_semicolon_en 管（空格出大写、回车出原数字）。
    if semi then
      if RMB and type(input) == "string" and input:match("^%d+%.?%d*$") then
        local num = input
        if num:sub(-1) == "." then num = num:sub(1, -2) end
        if num ~= "" then
          local ok2, t = pcall(RMB.to_rmb, num)
          if ok2 and type(t) == "string" and t ~= "" then
            yield(Candidate("cmd", seg.start, seg._end, t, "人民币大写"))
          end
        end
      end
      return
    end
  end

    if input == "help" then
        yield(Candidate("cmd", seg._end, seg.start, "请前往可可五笔官网：keke.kim", os.date("")))
    end

    if input == "conf" or input == "conv" then
        yield(Candidate("cmd", seg._end, seg.start, "请按 F4 或 Ctrl+0（数字零）", os.date("")))
    end
    
    if input == "date" then
        yield(Candidate("cmd", seg.start, seg._end, os.date("%Y年%m月%d日"), ""))
        yield(Candidate("cmd", seg.start, seg._end, os.date("%Y%m%d"), ""))
        yield(Candidate("cmd", seg.start, seg._end, os.date("%Y-%m-%d"), ""))
        yield(Candidate("cmd", seg.start, seg._end, os.date("%Y.%m.%d"), ""))
        yield(Candidate("cmd", seg.start, seg._end, os.date("%Y/%m/%d"), ""))
        yield(Candidate("cmd", seg.start, seg._end, os.date("%m-%d-%Y"), ""))
    end

    if input == "time" then
        yield(Candidate("cmd", seg.start, seg._end, os.date("%H:%M"), ""))
        yield(Candidate("cmd", seg.start, seg._end, os.date("%H时%M分"), ""))
        yield(Candidate("cmd", seg.start, seg._end, os.date("%H:%M:%S"), ""))
        yield(Candidate("cmd", seg.start, seg._end, os.date("%H时%M分%S秒"), ""))
        yield(Candidate("cmd", seg.start, seg._end, os.date("%Y%m%d%H%M%S"), "时间戳"))
    end

    local weekday = {'日', '一', '二', '三', '四', '五', '六'}
    if input == "week" then
        local w = tonumber(os.date("%w")) + 1
        yield(Candidate("cmd", seg.start, seg._end, "星期"..weekday[w], ""))
        yield(Candidate("cmd", seg.start, seg._end, "周"..weekday[w], ""))
        yield(Candidate("cmd", seg.start, seg._end, os.date("%A"), "英文全称"))
        yield(Candidate("cmd", seg.start, seg._end, os.date("%a"), "英文缩写"))
        yield(Candidate("cmd", seg.start, seg._end, os.date("第%W周"), "当年周数"))
    end
    
end

return translator
