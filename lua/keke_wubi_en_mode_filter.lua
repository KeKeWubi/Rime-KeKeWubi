-- 可可五笔 英文候选过滤器（两种英文直通模式共用）
-- keke_wubi_en_mode_filter.lua —— lua_filter，需放在 filters 最前面
-- 两种英文态下一律只放行纯 ASCII 候选

-- 是否处于任一英文直通态（读失败当关闭）
local function en_mode_on(ctx)
  local ok1, hint = pcall(function() return ctx:get_option("keke_en_hint") end)
  if ok1 and hint then return true end
  local ok2, semi = pcall(function() return ctx:get_option("keke_semi_en") end)
  if ok2 and semi then return true end
  return false
end

local function filter(input, env)
  local ok, on = pcall(en_mode_on, env.engine.context)
  if not ok or not on then
    -- 模式关闭（或读取失败）：原样放行
    for cand in input:iter() do
      yield(cand)
    end
    return
  end
  -- 英文直通态：只放行纯 ASCII 候选；
  -- 例外：分号态下的人民币大写候选（注释标记为「人民币大写」），只做预览
  for cand in input:iter() do
    local ok2, text = pcall(function() return cand.text end)
    local ok3, cmt = pcall(function() return cand.comment end)
    if ok3 and cmt == "人民币大写" then
      yield(cand)
    elseif ok2 and text ~= nil and text:match("^[\32-\126]+$") then
      yield(cand)
    end
  end
end

return filter
