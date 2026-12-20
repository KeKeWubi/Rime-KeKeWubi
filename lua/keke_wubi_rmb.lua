-- 可可五笔 · 数字 → 人民币大写（纯函数库）
-- 被 keke_wubi_semicolon_en.lua require，不在任何 schema 里注册；无副作用，可直接单测。
-- to_rmb("12345") -> "壹万贰仟叁佰肆拾伍元整"；超过 48 位返回 nil。

local function num_to_rmb(num_str)
    local digit = {'零','壹','贰','叁','肆','伍','陆','柒','捌','玖'}
    local inner_unit = {"", "拾", "佰", "仟"}
    local unit_dec = {'角','分'}
    
    local dot = num_str:find("%.")
    local integer_part, decimal_part
    if dot then
        integer_part = num_str:sub(1, dot-1)
        decimal_part = num_str:sub(dot+1):sub(1,2)
        -- 空的小数部分补成 "00"，与整数元走同一条路径
        decimal_part = decimal_part:gsub("[^0-9]", "")
        if #decimal_part == 0 then
            decimal_part = "00"
        elseif #decimal_part == 1 then
            decimal_part = decimal_part .. "0"
        end
    else
        integer_part = num_str
        decimal_part = "00"
    end
    integer_part = integer_part:gsub("^0+","")
    if integer_part == "" then integer_part = "0" end

    local jiao_num = tonumber(decimal_part:sub(1,1))
    local fen_num = tonumber(decimal_part:sub(2,2))

    local function conv_block(block)      -- 1~4 位，块内带 拾/佰/仟；前导零会变成「零」
        local buf, has_num, pending_zero = "", false, false
        local blen = #block
        for d_idx = 1, blen do
            local n = tonumber(block:sub(d_idx, d_idx))
            local iu = inner_unit[blen - d_idx + 1]
            if n > 0 then
                if pending_zero then
                    buf = buf .. "零"
                    pending_zero = false
                end
                buf = buf .. digit[n+1] .. iu
                has_num = true
            else
                pending_zero = true
            end
        end
        return buf, has_num
    end

    -- 万进规范单位，四位分级法，每 4 位一级：10^4 万、10^8 亿、10^12 兆 … 10^44 载
    local BIG_UNIT = { "", "万", "亿", "兆", "京", "垓", "秭", "穰", "沟", "涧", "正", "载" }

    -- 16 位以上：口语的「万亿」已经念不出来，改用万进单位，4 位一组直接对表，
    local function conv_big(s)
        local groups = {}
        local rev = s:reverse()
        for i = 1, #rev, 4 do
            table.insert(groups, 1, rev:sub(i, i + 3):reverse())
        end
        local cnt = #groups
        if cnt > #BIG_UNIT then return nil end   -- 超过 48 位（载 ≈ 10^44）没有通用单位，不出候选
        local out, pending_zero = "", false
        for gi = 1, cnt do
            local g = groups[gi]
            if tonumber(g) == 0 then
                if out ~= "" then pending_zero = true end
            else
                local b = conv_block(g)
                -- 中间整段为零要补一个「零」；段内自带前导零时 conv_block 已经补过，别补两次
                if out ~= "" and pending_zero and b:sub(1, 3) ~= "零" then
                    out = out .. "零"
                end
                out = out .. b .. BIG_UNIT[cnt - gi + 1]
                pending_zero = false
            end
        end
        if out == "" then return "零" end
        return out
    end

    local rmb_int
    if #integer_part > 15 then
        rmb_int = conv_big(integer_part)
        if not rmb_int then return nil end
    else
        -- 15 位以内：按「亿」分成 8 位段，段内再按「万」分成 4 位段，
        -- 读法是口语的「壹万贰仟叁佰肆拾伍亿」，不给每个 4 位组硬拼「万/亿」。
        local function conv_yi_seg(seg)      -- 不超过 8 位：高 4 位带「万」，低 4 位直接接
            if #seg > 4 then
                local hb, hn = conv_block(seg:sub(1, #seg - 4))
                local lb = conv_block(seg:sub(-4))
                return hb .. (hn and "万" or "") .. lb, hn or (lb ~= "")
            end
            return conv_block(seg)
        end

        -- 从右往左每 8 位切一段，越靠左越高的段进表头
        local yi_list = {}
        local int_rev = integer_part:reverse()
        for i = 1, #int_rev, 8 do
            table.insert(yi_list, 1, int_rev:sub(i, i + 7):reverse())
        end

        rmb_int = ""
        local seg_cnt = #yi_list
        for k = 1, seg_cnt do
            local seg = yi_list[k]
            if k == 1 then
                seg = seg:gsub("^0+", "")                    -- 最高段去前导零，别在开头冒出「零」
                if seg == "" then seg = "0" end
            elseif #seg < 8 then
                seg = string.rep("0", 8 - #seg) .. seg       -- 低位段补零，跨段的「零」由它自然产生
            end
            local buf, has_num = conv_yi_seg(seg)
            if has_num then
                rmb_int = rmb_int .. buf
                if k < seg_cnt then rmb_int = rmb_int .. "亿" end
            end
        end
    end

    if rmb_int == "" then
        rmb_int = "零"
    end
    rmb_int = rmb_int:gsub("零+", "零")
    local rmb = rmb_int .. "元"

    if jiao_num > 0 then
        rmb = rmb .. digit[jiao_num+1] .. unit_dec[1]
    end
    if fen_num > 0 then
        if jiao_num == 0 then
            rmb = rmb .. "零"
        end
        rmb = rmb .. digit[fen_num+1] .. unit_dec[2]
    end

    if decimal_part == "00" then
        rmb = rmb .. "整"
    end

    return rmb
end

return { to_rmb = num_to_rmb }
