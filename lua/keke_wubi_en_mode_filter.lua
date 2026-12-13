-- 可可五笔 英文提示模式候选过滤器
-- keke_wubi_en_mode_filter.lua  （lua_filter，需放在 filters 最前面）

local function filter(input, env)
  local ok, on = pcall(function()
    return env.engine.context:get_option("keke_en_hint")
  end)
  if not ok or not on then
    -- 模式关闭（或读取失败）：原样放行
    for cand in input:iter() do
      yield(cand)
    end
    return
  end
  -- 英文提示模式：只放行纯 ASCII 候选
  for cand in input:iter() do
    local ok2, text = pcall(function() return cand.text end)
    if ok2 and text ~= nil and text:match("^[\32-\126]+$") then
      yield(cand)
    end
  end
end

return filter
