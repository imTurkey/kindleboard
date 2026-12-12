local M = { interval = 7200 }
local function get(core, url)
    local f = io.popen("/usr/bin/curl -q -fsS --connect-timeout 6 --max-time 12 --max-filesize 65536 '" .. url .. "' 2>/dev/null", "r")
    if not f then return nil end
    local text = f:read('*a'); f:close()
    return core.decode(text)
end
local cities = { Shenzhen='深圳', Guangzhou='广州', Shanghai='上海', Beijing='北京', Hangzhou='杭州', Chengdu='成都', ['Hong Kong']='香港' }
function M.pull(core)
    local loc = get(core, 'https://ipwho.is/?fields=success,city,latitude,longitude')
    local lat, lon, name = 22.5431, 114.0579, '深圳'
    if loc and loc.success == true and type(loc.latitude)=='number' and type(loc.longitude)=='number' and math.abs(loc.latitude)<=90 and math.abs(loc.longitude)<=180 then
        lat,lon=loc.latitude,loc.longitude
        local city=type(loc.city)=='string' and loc.city:gsub('%c','') or ''
        name=cities[city] or (city ~= '' and city or '当前地区')
    end
    local r=get(core, ('https://api.open-meteo.com/v1/forecast?latitude=%.4f&longitude=%.4f&current=temperature_2m,weather_code&daily=temperature_2m_min,temperature_2m_max&timezone=auto&forecast_days=1'):format(lat,lon))
    if not r or not r.current or type(r.current.temperature_2m)~='number' then return nil end
    local d=r.daily or {}
    return { at=os.time(), city=name, temp=r.current.temperature_2m, code=r.current.weather_code,
        low=(d.temperature_2m_min or {})[1], high=(d.temperature_2m_max or {})[1] }
end
local codes={ [0]='晴', [1]='大部晴朗', [2]='局部多云', [3]='阴', [45]='雾', [48]='雾凇', [51]='毛毛雨', [53]='毛毛雨', [55]='毛毛雨', [56]='冻毛毛雨', [57]='冻毛毛雨', [61]='小雨', [63]='中雨', [65]='大雨', [66]='冻雨', [67]='冻雨', [71]='小雪', [73]='中雪', [75]='大雪', [77]='雪粒', [80]='小阵雨', [81]='阵雨', [82]='强阵雨', [85]='阵雪', [86]='强阵雪', [95]='雷雨', [96]='雷雨伴冰雹', [99]='雷雨伴冰雹' }
-- 返回两个值：基础信息行，和详细信息行
function M.describe(w)
    if not w or type(w.temp)~='number' then return '天气暂无数据','联网后更新' end
    -- 第一行：城市、天气、当前温度
    local now=('%s · %s · %.0f°C'):format(w.city,codes[w.code] or '天气',w.temp)
    -- 第二行：温度范围
    local range=(w.low and w.high) and ('最低 %.0f°  /  最高 %.0f°'):format(w.low,w.high) or ''
    if w.at and os.time()-w.at>=M.interval then range=range=='' and '缓存天气' or (range..'  ·  缓存') end
    return now,range
end
-- 专门为消息界面提供的紧凑格式（单行）
function M.describeCompact(w)
    if not w or type(w.temp)~='number' then return '天气暂无数据' end
    -- 合并所有信息到一行
    local tempRange = (w.low and w.high) and ('  /  最低 %.0f°  最高 %.0f°'):format(w.low,w.high) or ''
    local result = ('%s · %s · %.0f°C%s'):format(w.city,codes[w.code] or '天气',w.temp,tempRange)
    if w.at and os.time()-w.at>=M.interval then result = result .. '  ·  缓存' end
    return result
end
return M
