local WidgetContainer=require('ui/widget/container/widgetcontainer')
local UI=require('ui/uimanager')
local Info=require('ui/widget/infomessage')
local ffiutil=require('ffi/util')
local logger=require('logger')
local dir=debug.getinfo(1,'S').source:sub(2):match('^(.*/)') or 'plugins/kindleboard.koplugin/'
local core=dofile(dir..'core.lua')
local weather=dofile(dir..'weather.lua')
local layout=dofile(dir..'layout.lua')
local Board=dofile(dir..'dashboard.lua')
local f=io.open(dir..'calendar.json','rb')
local calendar
if f then calendar=core.decode(f:read('*a')); f:close() end
local inbox,state,load_source,load_warning=dofile(dir..'inbox.lua').open(core)
if not state then state=core.newState() end
local forecast=core.read('weather.json')
local Plugin=WidgetContainer:extend{name='kindleboard',is_doc_only=false}
local owner,board,suspended,paused,status,opened
if not inbox then status='本地消息无法读取，同步已暂停' end
-- 调整同步间隔：消息30分钟，天气2小时
local jobs={messages={interval=1800},weather={interval=7200}}
local function notifyBoard() if board and not board.closed then board:invalidate(true) end end
local function persist(reason)
    if not inbox then return false end
    local ok,err=inbox:save(state)
    if err then logger.warn('kindleboard: inbox storage',reason,err) end
    if ok then logger.info('kindleboard: inbox committed',reason,'revision',inbox.revision,'pending',#state.pending) end
    return ok
end
local function saveChange(reverse,reason)
    if not reverse then return end
    if not persist(reason) then
        reverse();logger.warn('kindleboard: state write failed');return
    end
    notifyBoard()
end
local function closeBoard()
    if board and not board.closed then UI:close(board) end
    board=nil
end
local function openBoard()
    if not owner or suspended or (board and not board.closed) then return end
    board=Board:new{calendar=calendar,layout=layout,items=function() return state.pending,state.undo end,
        weather=function() return weather.describe(forecast) end,
        weatherCompact=function() return weather.describeCompact(forecast) end,
        leave=closeBoard,dismiss=function(id) saveChange(layout.dismiss(state,id),'dismiss') end,
        restore=function() saveChange(layout.undo(state),'undo') end}
    UI:show(board)
end
local function consume(name,r)
    if not r or r.error then
        if name=='messages' then status='同步失败：'..tostring(r and r.error or 'worker') end
        logger.warn('kindleboard:',name,'sync failed',r and r.error or 'worker')
        return
    end
    if name=='weather' then
        if core.save('weather.json',r) then forecast=r;notifyBoard() end
    else
        if not inbox then return end
        local backup={cursor=state.cursor,undo=state.undo,pending={},seen={}}
        for i,m in ipairs(state.pending) do backup.pending[i]=m end
        for id,ts in pairs(state.seen) do backup.seen[id]=ts end
        if core.merge(state,r.items or {}) then
            if not persist('sync') then state=backup;status='无法保存消息';return end
            notifyBoard()
        end
        status='上次同步成功：'..os.date('!%m-%d %H:%M',os.time()+28800)
        logger.info('kindleboard: sync OK, pending',#state.pending)
    end
end
local function allowed(name) return owner and not suspended and (name~='messages' or (inbox and not paused)) end
local function configureJob(name,j)
    j.collect=function()
        if not j.pid then return end
        if not ffiutil.isSubProcessDone(j.pid) then UI:scheduleIn(1,j.collect);return end
        j.pid=nil
        local r=core.read(j.result);core.remove(j.result);j.result=nil
        consume(name,r)
        if name=='weather' and (not r or r.error) and allowed(name) then
            UI:unschedule(j.run);UI:scheduleIn(300,j.run)
        end
    end
    j.run=function()
        UI:unschedule(j.run)
        if not allowed(name) then return end
        UI:scheduleIn(j.interval,j.run)
        if j.pid then return end
        j.last=os.time()
        local cursor=state.cursor
        local child=ffiutil.runInSubProcess(function(p)
            local ok,r=pcall(function()
                if name=='messages' then return core.pull(cursor) end
                return weather.pull(core)
            end)
            core.save('board-'..name..'-'..p..'.json',(ok and r) or {error='worker_or_network'})
        end)
        if child then j.pid=child;j.result='board-'..name..'-'..child..'.json';UI:scheduleIn(1,j.collect) end
    end
end
for name,j in pairs(jobs) do configureJob(name,j) end
local function schedule()
    for name,j in pairs(jobs) do
        UI:unschedule(j.run)
        if allowed(name) then
            local stamp=name=='weather' and ((forecast and forecast.at) or j.last) or j.last
            local delay=stamp and math.min(j.interval,math.max(1,j.interval-(os.time()-stamp))) or 1
            UI:scheduleIn(delay,j.run)
        end
    end
end
local function autoOpen()
    if opened or not owner or suspended then return end
    local top=UI:getTopmostVisibleWidget()
    if top==owner.ui or top==owner.ui.dialog then opened=true;openBoard()
    else UI:scheduleIn(2,autoOpen) end
end
function Plugin:init()
    owner=self;suspended=false
    local key='kindleboard_messages_paused'
    paused=G_reader_settings:isTrue(key) or (not G_reader_settings:has(key) and G_reader_settings:isTrue('feishumessages_paused'))
    self.ui.menu:registerToMainMenu(self)
    schedule()
    UI:unschedule(autoOpen)
    if not opened then UI:scheduleIn(1,autoOpen) end
    logger.info('kindleboard: inbox loaded',load_source,'revision',inbox and inbox.revision or '-', 'pending',#state.pending)
    if load_warning then logger.warn('kindleboard: inbox migration',load_warning) end
end
local function sleep()
    suspended=true;UI:unschedule(autoOpen)
    for _,j in pairs(jobs) do UI:unschedule(j.run) end
end
local function resume()
    suspended=false;schedule()
    if not opened then UI:unschedule(autoOpen);UI:scheduleIn(1,autoOpen) end
end
function Plugin:onSuspend() if owner==self then sleep() end end
function Plugin:onResume() if owner==self then resume() end end
function Plugin:onNetworkConnected()
    if owner==self then
        for name,j in pairs(jobs) do
            if allowed(name) and (name=='messages' or not forecast or os.time()-forecast.at>=j.interval) then
                UI:unschedule(j.run);UI:scheduleIn(2,j.run)
            end
        end
    end
end
function Plugin:onCloseWidget()
    if owner~=self then return end
    sleep();owner=nil;closeBoard()
end
function Plugin:addToMainMenu(menu)
    menu.kindleboard={text='kindleboard',sorting_hint='tools',sub_item_table={
        {text='打开全屏看板',callback=function() opened=true;UI:scheduleIn(0.35,openBoard) end},
        {text='立即同步消息',enabled_func=function() return inbox~=nil and not paused and not jobs.messages.pid end,callback=jobs.messages.run},
        {text='启用消息自动同步',checked_func=function() return not paused end,callback=function()
            paused=not paused;G_reader_settings:saveSetting('kindleboard_messages_paused',paused);G_reader_settings:flush();schedule()
        end},
        {text_func=function() return '状态（'..#state.pending..' 条消息）' end,callback=function() UI:show(Info:new{text=status or '尚未同步'}) end},
    }}
end
return Plugin
