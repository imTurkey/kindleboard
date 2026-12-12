-- Private, durable local inbox. Both generations contain messages AND the sync cursor.
local sync=require('ffi/util')
local lfs=require('libs/libkoreader-lfs')
local json=require('rapidjson')
local M={}
local function valid(s)
    if type(s)~='table' or type(s.cursor)~='number' or type(s.pending)~='table' or type(s.seen)~='table' then return false end
    local function message(m) return type(m)=='table' and type(m.id)=='string' and type(m.text)=='string' end
    for k,m in pairs(s.pending) do
        if type(k)~='number' or k%1~=0 or k<1 or k>#s.pending or not message(m) then return false end
    end
    for i=1,#s.pending do if not message(s.pending[i]) then return false end end
    return s.undo==nil or (type(s.undo)=='table' and message(s.undo.item) and type(s.undo.index)=='number')
end
function M.open(core)
    local store={ revision=0 }
    function store:save(state)
        if not valid(state) then return false,'invalid_state' end
        local revision=self.revision+1
        local file=core.dir..'/inbox-'..(revision%2)..'.json'
        -- rapidjson preserves the JSON object/array type on decoded tables.
        -- Older empty queues were saved as {}, so appending numeric keys to a
        -- reloaded queue did not make it an array: encoding dropped the cards.
        local pending=json.array({})
        for i,item in ipairs(state.pending) do pending[i]=item end
        local snapshot={cursor=state.cursor,pending=pending,seen=state.seen,undo=state.undo}
        local ok,encoded=pcall(json.encode,{revision=revision,state=snapshot})
        if not ok or type(encoded)~='string' then return false,'encode' end
        local check=core.decode(encoded)
        if not check or not valid(check.state) or #check.state.pending~=#pending then return false,'incomplete_snapshot' end
        local temp=file..'.tmp'
        local f,err=io.open(temp,'wb')
        if not f then return false,err end
        ok,err=f:write(encoded)
        if ok then ok,err=f:flush() end
        if ok then ok,err=sync.fsyncOpenedFile(f,true) end
        local closed,closeerr=f:close()
        if not ok or not closed then os.remove(temp);return false,err or closeerr end
        ok,err=os.rename(temp,file)
        if not ok then os.remove(temp);return false,err end
        self.revision=revision
        ok,err=sync.fsyncDirectory(core.dir)
        -- After rename the new state is visible; do not roll it back only in memory.
        return true,not ok and (err or 'directory_fsync') or nil
    end
    local seenfile=false
    local best
    for i=0,1 do
        local name='inbox-'..i..'.json'
        if lfs.attributes(core.dir..'/'..name) then seenfile=true end
        local r=core.read(name)
        if r and type(r.revision)=='number' and r.revision>=1 and r.revision%2==i and valid(r.state) and (not best or r.revision>best.revision) then best=r end
    end
    if best then
        store.revision=best.revision
        -- Drop decoder metatables in memory too, even for legacy {} queues.
        local pending={}
        for i,item in ipairs(best.state.pending) do pending[i]=item end
        best.state.pending=pending
        return store,best.state,'local'
    end
    if seenfile then return nil,nil,'inbox_unreadable' end
    local legacy=core.read('state.json')
    if not legacy and lfs.attributes(core.dir..'/state.json') then return nil,nil,'legacy_unreadable' end
    if not legacy then return store,core.newState(),'new' end
    local ok,err=store:save(legacy)
    if not ok then return nil,nil,err end
    local pending={}
    for i,item in ipairs(legacy.pending) do pending[i]=item end
    legacy.pending=pending
    return store,legacy,'migrated',err
end
return M
