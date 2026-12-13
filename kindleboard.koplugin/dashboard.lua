local InputContainer=require('ui/widget/container/inputcontainer')
local Geom=require('ui/geometry')
local GestureRange=require('ui/gesturerange')
local Device=require('device')
local Screen=Device.screen
local BB=require('ffi/blitbuffer')
local Font=require('ui/font')
local Text=require('ui/widget/textwidget')
local Box=require('ui/widget/textboxwidget')
local UI=require('ui/uimanager')
local PluginShare=require('pluginshare')
local M=InputContainer:extend{modal=true,covers_fullscreen=true}
local white, black, grey, mid=BB.COLOR_WHITE,BB.COLOR_BLACK,BB.COLOR_GRAY_E,BB.COLOR_GRAY_7
local fonts={'cfont','tfont','infont','freefont/FreeSerif.ttf'}
local week={'日','一','二','三','四','五','六'}
local floor=math.floor
local function inside(r,p) return r and p and p.x>=r.x and p.x<r.x+r.w and p.y>=r.y and p.y<r.y+r.h end
function M.calendarText(c,now)
    if not c then return '农历暂无数据','节气暂无数据' end
    local i=floor((now+28800)/86400)-c.first_day
    local lunar=c.days[i+1]
    if not lunar then return '农历超出离线历表范围','节气暂无数据' end
    local prev,nextterm
    for _,t in ipairs(c.terms) do
        if t[1]<=i then prev=t else nextterm=t;break end
    end
    local a=prev and (prev[1]==i and ('今天 '..prev[2]) or (prev[2]..'已过 '..(i-prev[1])..' 天')) or '—'
    local b=nextterm and ('距'..nextterm[2]..' '..(nextterm[1]-i)..' 天') or '—'
    return '农历 '..lunar,a..'  /  '..b
end
function M:init()
    self.dimen=Screen:getSize()
    self.ges_events.TapBoard={GestureRange:new{ges='tap',range=self.dimen}}
    self.key_events.Back={{'Back'}}
    self.previousMessageCount = 0
    self.clock=function()
        if self.closed or self.sleeping then return end
        self:invalidate(false)
        self:armClock()
    end
    self.keepAwake=function()
        if not self.awake or self.closed or self.sleeping then return end
        Device:getPowerDevice():resetT1Timeout()
        UI:scheduleIn(240,self.keepAwake)
    end
end
function M:armClock()
    UI:unschedule(self.clock)
    UI:scheduleIn(60-os.time()%60+0.15,self.clock)
end
function M:holdAwake()
    if self.awake or self.closed or self.sleeping then return end
    self.previousAutoSuspend=PluginShare.pause_auto_suspend
    PluginShare.pause_auto_suspend=true
    self.awake=true
    -- Kindle powerd has its own idle timer. Avoid a persistent screensaver lock.
    if Device:isKindle() then self.keepAwake() end
end
function M:releaseAwake()
    if not self.awake then return end
    self.awake=false
    UI:unschedule(self.keepAwake)
    PluginShare.pause_auto_suspend=self.previousAutoSuspend
    self.previousAutoSuspend=nil
end
function M:onShow() 
    local items = self.items()
    self.previousMessageCount = #items
    self:holdAwake()
    self:armClock()
    self:invalidate(true) 
end
function M:onSuspend() self.sleeping=true;self:releaseAwake();UI:unschedule(self.clock) end
function M:onResume()
    if self.closed then return end
    self.sleeping=false;self:holdAwake();self:invalidate(true);self:armClock()
end
function M:onBack() self.leave();return true end
function M:onScreenResize() self.dimen=Screen:getSize();self.ges_events.TapBoard={GestureRange:new{ges='tap',range=self.dimen}};self:invalidate(true) end
function M:onCloseWidget()
    self.closed=true;self:releaseAwake();UI:unschedule(self.clock)
    UI:setDirty(nil,'ui',self.dimen)
end
function M:invalidate(full)
    if not self.closed and not self.sleeping then
        -- 检查消息数量变化，自动切换视图
        local items = self.items()
        local currentCount = #items
        if self.previousMessageCount == 0 and currentCount > 0 and self.view == 'clock' then
            -- 从无消息到有消息，自动切换到消息视图
            self.view = 'messages'
            self.tiles = {}
            full = true
        end
        self.previousMessageCount = currentCount
        UI:setDirty(self, full and 'ui' or 'partial', full and self.dimen or self.clockRegion or self.dimen)
    end
end
function M:showsMessages(items)
    if self.view then return self.view=='messages' end
    return #items>0
end
local function line(bb,text,x,y,w,maxh,size,font,align)
    if maxh<2 or w<2 then return end
    local face=Font:getFace(font or 'cfont',size)
    while face.size>maxh and size>5 do size=size-1;face=Font:getFace(font or 'cfont',size) end
    local t=Text:new{text=text,face=face,max_width=w}
    local d=t:getSize()
    while (d.h>maxh or t:isTruncated()) and size>6 do
        t:free();size=size-1
        t=Text:new{text=text,face=Font:getFace(font or 'cfont',size),max_width=w};d=t:getSize()
    end
    if d.h<=maxh then t:paintTo(bb,x+(align=='left' and 0 or (align=='right' and w-d.w or floor((w-d.w)/2))),y+floor((maxh-d.h)/2)) end
    t:free()
end
-- Never give a short message a height-limited (paged/truncated) widget.
local function fit(r,p,background)
    if r.w<5 or r.h<5 then return end
    local pad=math.max(2,math.min(p,floor(math.sqrt(math.min(r.w,r.h))*.65)))
    local font=fonts[r.style%#fonts+1]
    local align=r.style%2==0 and 'center' or 'left'
    local scale=Screen:scaleBySize(20)/20
    local function search(inset)
        local w,h=r.w-2*inset,r.h-2*inset
        if w<3 or h<3 then return end
        local lo,hi,best=5,math.max(5,floor(math.min(w,h)/scale))
        while lo<=hi do
            local size=floor((lo+hi)/2)
            local face=Font:getFace(font,size)
            if face.size>w or face.size>h then hi=size-1
            else
                local t=Box:new{text=r.text,face=face,width=w,alignment=align,line_height=.20,bgcolor=background}
                if t:getSize().h<=h then
                    if best then best:free() end
                    best=t;r.font_size=size;lo=size+1
                else t:free();hi=size-1 end
            end
        end
        if best then return best,inset,false end
        if r.long and inset==2 then
            local face=Font:getFace(font,5)
            if face.size*1.6<=h and face.size*2<=w then
                local t=Box:new{text=r.text,face=face,width=w,height=h-3,height_adjust=true,height_overflow_show_ellipsis=true,alignment=align,line_height=.20,bgcolor=background}
                if t:getSize().h<=h then return t,inset,true end
                t:free()
            end
        end
    end
    local t,inset,abridged=search(pad)
    if not t and pad>2 then return search(2) end
    return t,inset,abridged
end
function M:paintTo(bb)
    local W,H=self.dimen.w,self.dimen.h
    local p=math.max(6,floor(math.min(W,H)*0.024))
    local function fill(x,y,w,h,c) if w>0 and h>0 then bb:paintRect(x,y,w,h,c) end end
    local function rule(x,y,w) fill(x,y,w,math.max(1,floor(p/8)),black) end
    local now=os.time(); local d=os.date('!*t',now+28800)
    local time=('%02d:%02d'):format(d.hour,d.min)
    local day=('%04d 年 %02d 月 %02d 日  ·  星期%s'):format(d.year,d.month,d.day,week[d.wday])
    local lunar,term=M.calendarText(self.calendar,now)
    local w1,w2=self.weather()
    local items, undo=self.items()
    local footer=math.max(floor(H*.055),p*2)
    local batteryHeight=Screen:scaleBySize(28)
    local batteryY=floor(p/4)
    local top=floor(H*.135)
    local overflow=0
    self.tiles={}
    fill(0,0,W,H,white)
    local messages=self:showsMessages(items)
    if not messages then
        -- 全屏时钟模式：保持原有的两行天气显示
        self.clockRegion=Geom:new{x=0,y=0,w=W,h=H-footer}
        local clockfont=math.min(260,floor(W/3.55))
        line(bb,time,p,floor(H*.045),W-2*p,floor(H*.29),clockfont,'tfont')
        rule(floor(W*.18),floor(H*.365),floor(W*.64))
        line(bb,day,p,floor(H*.394),W-2*p,floor(H*.075),32,'tfont')
        line(bb,lunar,p,floor(H*.48),W-2*p,floor(H*.07),28)
        line(bb,term,p,floor(H*.562),W-2*p,floor(H*.068),23)
        fill(p,floor(H*.675),W-2*p,floor(H*.185),grey)
        line(bb,w1,2*p,floor(H*.69),W-4*p,floor(H*.075),32,'tfont')
        line(bb,w2,2*p,floor(H*.775),W-4*p,floor(H*.061),20)
    else
        -- 为右上角电量预留空间，保留日期、节气和天气三行布局。
        local headerTop=batteryY+batteryHeight
        top=top+headerTop
        self.clockRegion=Geom:new{x=0,y=0,w=W,h=top}
        local left=floor(W*.33)
        line(bb,time,p,headerTop+floor(p/2),left-p*2,top-headerTop-p,64,'tfont','left')
        local shortday=('%04d-%02d-%02d · 周%s'):format(d.year,d.month,d.day,week[d.wday])
        -- 三行布局：日期+农历、节气、天气（紧凑格式）
        local header=math.floor((top-headerTop-p/2)/3)
        local start=headerTop+math.floor(p/4)
        line(bb,shortday..'  /  '..lunar,left,start,W-left-p,header,20,'tfont','left')
        line(bb,term,left,start+header,W-left-p,header,18,'cfont','left')
        -- 天气使用紧凑格式（单行包含所有信息）
        local weatherCompact = self.weatherCompact and self.weatherCompact() or w1
        line(bb,weatherCompact,left,start+2*header,W-left-p,header,16,'cfont','left')
        local area=H-top-footer
        -- Stable across clock/weather redraws, regenerated when pending IDs change.
        local gap=math.max(3,floor(p*.62))
        local best
        for variant=0,2 do
            local tiles=self.layout.tiles(items,p,top,W-2*p,area,variant==2 and 2 or gap,variant)
            local missing=0
            for _,r in ipairs(tiles) do
                r.background=r.style%3==0 and grey or white
                r.widget,r.pad,r.extra_abbreviation=fit(r,p,r.background)
                if not r.widget then missing=missing+1 end
            end
            local function release(set) for _,r in ipairs(set) do if r.widget then r.widget:free();r.widget=nil end end end
            if not best or missing<overflow then
                if best then release(best) end
                best,overflow=tiles,missing
            else release(tiles) end
            if overflow==0 then break end
        end
        -- A completely overfilled layout must still let the reader dismiss
        -- visible cards and make room. Preserve every waiting item in the inbox.
        if overflow==#items and #items>1 then
            local n=math.min(24,math.floor(#items/2))
            repeat
                local subset={}
                for i=1,n do subset[i]=items[i] end
                local tiles=self.layout.tiles(subset,p,top,W-2*p,area,2,2)
                local shown=0
                for _,r in ipairs(tiles) do
                    r.background=r.style%3==0 and grey or white
                    r.widget,r.pad,r.extra_abbreviation=fit(r,p,r.background)
                    if r.widget then shown=shown+1 end
                end
                if shown>0 then best,overflow=tiles,#items-shown;break end
                n=math.floor(n/2)
            until n==0
        end
        self.tiles=best
        if #items==0 then line(bb,'没有待查看消息',p,top,W-2*p,area,24,'cfont') end
        for _,r in ipairs(self.tiles) do
            if r.w>1 and r.h>1 then
                fill(r.x,r.y,r.w,r.h,black)
                fill(r.x+1,r.y+1,r.w-2,r.h-2,r.background)
                if r.widget then
                    local t=r.widget
                    t:paintTo(bb,r.x+r.pad,r.y+floor((r.h-t:getSize().h)/2));t:free()
                    r.widget=nil;r.drawn=true
                else
                    line(bb,'暂放不下',r.x+2,r.y+1,r.w-4,r.h-2,13,'cfont')
                end
            end
        end
    end
    -- Read battery capacity only when the board already repaints; no extra timer.
    local power=Device:getPowerDevice()
    local capacity=power and tonumber(power:getCapacity())
    local battery='电量 --%'
    if capacity and capacity>=0 and capacity<=100 then
        battery=('电量 %d%%'):format(floor(capacity))
    end
    line(bb,battery,p,batteryY,W-2*p,batteryHeight,20,'cfont','right')
    rule(p,H-footer,W-2*p)
    local bw=math.max(floor(W*.19),p*3)
    self.exitRect={x=p,y=H-footer,w=bw,h=footer}
    self.undoRect=undo and {x=W-p-bw,y=H-footer,w=bw,h=footer} or nil
    self.toggleRect={x=p+bw,y=H-footer,w=W-2*(p+bw),h=footer}
    -- 统一三个按钮的UI：相同字体、字号和灰色背景
    fill(p,H-footer+floor(p/3),bw,footer-floor(2*p/3),grey)
    line(bb,'退出看板',p,H-footer,bw,footer,20,'tfont')
    local label=messages and '切换到全屏时钟' or ('切换到消息（'..#items..'）')
    if messages and overflow>0 then label=label..' · '..overflow..' 条待显示' end
    local r=self.toggleRect
    fill(r.x+p,r.y+floor(p/3),r.w-2*p,r.h-floor(2*p/3),grey)
    line(bb,label,r.x+2*p,r.y,r.w-4*p,r.h,20,'tfont')
    if undo then
        fill(self.undoRect.x+p,self.undoRect.y+floor(p/3),bw-2*p,footer-floor(2*p/3),grey)
        line(bb,'撤销',self.undoRect.x,H-footer,bw,footer,20,'tfont')
    end
end
function M:onTapBoard(_,g)
    local p=g and g.pos
    if inside(self.exitRect,p) then self.leave();return true end
    if inside(self.toggleRect,p) then
        local items=self.items()
        self.view=self:showsMessages(items) and 'clock' or 'messages'
        self.tiles={}
        UI:setDirty(self,'flashui',self.dimen)
        return true
    end
    if inside(self.undoRect,p) then self.restore();return true end
    for _,r in ipairs(self.tiles or {}) do 
        if inside(r,p) then 
            if r.drawn then 
                self.dismiss(r.item.id)
                -- 检查是否所有消息都已清空，自动切换到全屏时钟
                UI:tickAfterNext(function()
                    local current_items = self.items()
                    if #current_items == 0 and self.view ~= 'clock' then
                        self.view = 'clock'
                        self.tiles = {}
                        self.previousMessageCount = 0
                        UI:setDirty(self,'flashui',self.dimen)
                    end
                end)
            end
            return true 
        end 
    end
    return true
end
return M
