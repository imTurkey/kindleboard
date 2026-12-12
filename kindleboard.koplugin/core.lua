local json = require("rapidjson")
local M = { dir = "/var/local/koreader-feishu" }
local base = "https://open.feishu.cn/open-apis/"
local function decode(raw)
    if not raw then return nil end
    local ok, value = pcall(json.decode, raw)
    if ok and type(value) == "table" then return value end
end
M.decode = decode
function M.read(name)
    local f = io.open(M.dir .. "/" .. name, "rb")
    if not f then return nil end
    local raw = f:read("*a")
    f:close()
    return decode(raw)
end
local function path(name) return M.dir .. "/" .. name end
function M.remove(name) os.remove(path(name)) end
function M.save(name, value)
    local dest = path(name)
    local f = io.open(dest .. ".tmp", "wb")
    if not f then return false end
    local ok = f:write(json.encode(value))
    local closed = f:close()
    if ok and closed and os.rename(dest .. ".tmp", dest) then return true end
    os.remove(dest .. ".tmp")
    return false
end
local function q(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end
local function request(extra)
    local pipe = io.popen("/usr/bin/curl -q -sS --connect-timeout 8 --max-time 22 --max-filesize 4194304 " .. extra .. " 2>/dev/null", "r")
    if not pipe then return nil end
    local raw = pipe:read("*a")
    pipe:close()
    return decode(raw)
end
local function code(resp) return resp and tonumber(resp.code) or "network_or_json" end
local function auth(cfg, force)
    local t = not force and M.read("token.json")
    if t and type(t.token) == "string" and (tonumber(t.until_time) or 0) > os.time() + 120 then return t.token end
    local response = request("-H 'Content-Type: application/json' --data-binary " .. q("@" .. path("app.json")) .. " " .. q(base .. "auth/v3/tenant_access_token/internal"))
    if code(response) ~= 0 or type(response.tenant_access_token) ~= "string" or not response.tenant_access_token:match("^[%w_%-%.]+$") then
        return nil, "auth:" .. tostring(code(response))
    end
    local token = response.tenant_access_token
    M.save("token.json", { token = token, until_time = os.time() + (tonumber(response.expire) or 0) })
    return token
end
local function fetch_page(chat, token, cursor, page)
    -- Use a file in the private directory rather than exposing the bearer in argv.
    if type(token) ~= "string" or not token:match("^[%w_%-%.]+$") then return nil end
    local header = path("bearer.header")
    local f = io.open(header, "wb")
    if not f then return nil end
    local written = f:write("Authorization: Bearer ", token, "\n")
    local closed = f:close()
    if not written or not closed then os.remove(header); return nil end
    local extra = "-G -H " .. q("@" .. header) .. " --data-urlencode 'container_id_type=chat' --data-urlencode " .. q("container_id=" .. chat) ..
        " --data-urlencode 'sort_type=ByCreateTimeDesc' --data-urlencode 'page_size=50'"
    if cursor > 0 then extra = extra .. " --data-urlencode " .. q("start_time=" .. math.max(0, math.floor(cursor / 1000) - 120)) end
    if page then extra = extra .. " --data-urlencode " .. q("page_token=" .. page) end
    local result = request(extra .. " " .. q(base .. "im/v1/messages"))
    os.remove(header)
    return result
end
function M.pull(cursor)
    local cfg = M.read("config.json")
    if not cfg or type(cfg.chat_id) ~= "string" or not cfg.chat_id:match("^oc_[%w]+$") then return { error = "config" } end
    local token, err = auth(cfg)
    if not token then return { error = err } end
    local items, page, renewed, baseline = {}, nil, false, cursor == 0
    for _ = 1, 25 do
        local resp = fetch_page(cfg.chat_id, token, cursor, page)
        local c = code(resp)
        if not renewed and (c == 99991661 or c == 99991663 or c == 99991664 or c == 99991668 or c == 99991671) then
            renewed = true
            token, err = auth(cfg, true)
            if not token then return { error = err } end
            resp = fetch_page(cfg.chat_id, token, cursor, page)
            c = code(resp)
        end
        if c ~= 0 or type(resp.data) ~= "table" then return { error = "messages:" .. tostring(c) } end
        if type(resp.data.items) == "table" then
            for _, item in ipairs(resp.data.items) do
                if item.chat_id == cfg.chat_id and type(item.message_id) == "string" then
                    local ts = tonumber(item.create_time)
                    if ts then
                        local entry = { id = item.message_id, ts = ts }
                        if not item.deleted then
                            if item.msg_type == "text" then
                                local body = item.body and decode(item.body.content)
                                if body and type(body.text) == "string" then entry.text = body.text end
                            else
                                local labels = { image = "图片", file = "文件", audio = "语音", video = "视频", media = "视频", post = "富文本", sticker = "表情" }
                                entry.text = "[" .. (labels[item.msg_type] or "非文本消息") .. "，请在飞书查看]"
                            end
                        end
                        items[#items + 1] = entry
                    end
                end
            end
        end
        if baseline or not resp.data.has_more then return { items = items } end
        local next_page = resp.data.page_token
        if type(next_page) ~= "string" or next_page == "" or next_page == page then return { error = "pagination" } end
        page = next_page
    end
    return { error = "pagination_limit" }
end
function M.newState()
    return { cursor = 0, pending = {}, seen = {} }
end
function M.merge(state, items)
    local changed, cursor = false, state.cursor
    table.sort(items, function(a, b) return a.ts < b.ts or (a.ts == b.ts and a.id < b.id) end)
    for _, item in ipairs(items) do
        if item.ts > cursor then cursor = item.ts end
        if not state.seen[item.id] and item.ts >= state.cursor - 120000 then
            changed = true
            state.seen[item.id] = item.ts
            if item.text and item.text:find("%S") then
                local text = item.text:gsub("[%z\1-\8\11\12\14-\31\127]", "")
                state.pending[#state.pending + 1] = { id = item.id, ts = item.ts, text = text }
            end
        end
    end
    if cursor > state.cursor then changed, state.cursor = true, cursor end
    for id, ts in pairs(state.seen) do
        if ts < state.cursor - 120000 then state.seen[id] = nil; changed = true end
    end
    return changed
end
function M.dismiss(state, id)
    if state.pending[1] and state.pending[1].id == id then
        return table.remove(state.pending, 1)
    end
end
return M
