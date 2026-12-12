local M={}
function M.hash(s)
    local h=13
    for i=1,#s do h=(h*131+s:byte(i))%2147483647 end
    return h
end
function M.preview(text)
    -- Count UTF-8 code points, not bytes. Never abbreviate at exactly 100.
    local count, boundary, units, row = 0, nil, 0, 0
    text=text:gsub('\r\n','\n'):gsub('\r','\n')
    for pos, char in text:gmatch('()([%z\1-\127\194-\244][\128-\191]*)') do
        count=count+1
        if count==101 then boundary=pos; break end
        if char=='\n' then units=units+math.max(7,row)+2; row=0
        else row=row+(#char==1 and .57 or 1) end
    end
    units=units+math.max(row,1)
    return boundary and (text:sub(1,boundary-1)..'…') or text, boundary~=nil, 9+units
end
function M.tiles(items,x,y,w,h,gap,variant)
    local out, order, ids={}, {}, {}
    for i,item in ipairs(items) do order[i]=item; ids[i]=item.id end
    local seed=M.hash(table.concat(ids,':')..':'..(variant or 0))
    local function rand() seed=(seed*48271)%2147483647; return seed/2147483647 end
    for i=#order,2,-1 do local j=1+math.floor(rand()*i); order[i],order[j]=order[j],order[i] end
    local sums={ [0]=0 }
    for i,item in ipairs(order) do
        local text,long,weight=M.preview(item.text)
        order[i]={item=item,text=text,long=long,weight=weight}
        sums[i]=sums[i-1]+weight
    end
    -- Notes on an open canvas: one deliberately off-center; two in
    -- separate vertical bands with opposing horizontal anchors.
    if #order>0 and #order<=2 and (variant or 0)<2 then
        local left=rand()<.5
        local band=#order==1 and h or math.floor(h*.5)
        for i,node in ipairs(order) do
            local load=math.min(1,math.sqrt(node.weight/109))
            local bw=math.floor(w*(.43+.32*load+.06*rand()))
            local bh=math.floor(band*(.38+.45*load+.06*rand()))
            local bias=left and (.04+.20*rand()) or (.76+.20*rand())
            local ybias=#order==1 and (.14+.58*rand()) or (i==1 and (.15+.26*rand()) or (.57+.30*rand()))
            out[i]={item=node.item,text=node.text,long=node.long,
                x=x+math.floor((w-bw)*bias),y=y+(i-1)*band+math.floor((band-bh)*ybias),
                w=bw,h=bh,style=M.hash(node.item.id)}
            left=not left
        end
        return out
    end
    -- Spread a handful of notes across the whole board, like the two-note
    -- layout. Solo bands alternate sides; paired bands use opposite edges
    -- and different vertical anchors. Keep all offset inside disjoint slots.
    local count=#order
    if count>=3 and count<=7 and (variant or 0)<2 and w>=120 and h>=160 then
        local rows=({[3]={1,1,1},[4]={1,2,1},[5]={2,1,2},[6]={2,1,2,1},[7]={2,2,1,2}})[count]
        local roomy=(variant or 0)==1
        local slots,total={},0
        local first=1
        for i,n in ipairs(rows) do
            local weight=0
            for j=first,first+n-1 do weight=math.max(weight,order[j].weight) end
            slots[i]=6+math.sqrt(weight)
            total=total+slots[i]
            first=first+n
        end
        local left=rand()<.5
        local used,index=0,1
        for i,n in ipairs(rows) do
            local Y=y+math.floor(h*used/total)
            used=used+slots[i]
            local H=y+math.floor(h*used/total)-Y
            local splitat
            if n==2 then
                local a,b=order[index].weight,order[index+1].weight
                splitat=math.floor(w*math.max(.36,math.min(.64,.5+.43*(a-b)/(a+b))))
            end
            for j=1,n do
                local X,W=x,w
                local near_left=left
                if n==2 then
                    X,W=j==1 and x or x+splitat,j==1 and splitat or w-splitat
                    near_left=j==1
                end
                local node=order[index]
                local load=math.min(1,math.sqrt(node.weight/109))
                local bw=math.floor(W*(n==1 and (.48+.35*load+.05*rand()+(roomy and .08 or 0)) or (.79+.16*load+(roomy and .04 or 0))))
                local bh=math.floor(H*(.49+.33*load+.04*rand()+(roomy and .10 or 0)))
                local bias=.02+.09*rand()
                local by=(n==1 and i or i+j)%2==0 and (.70+.25*rand()) or (.05+.25*rand())
                out[index]={item=node.item,text=node.text,long=node.long,
                    x=X+math.floor((W-bw)*(near_left and bias or 1-bias)),
                    y=Y+math.floor((H-bh)*by),w=bw,h=bh,style=M.hash(node.item.id)}
                index=index+1
            end
            left=not left
        end
        return out
    end
    local function split(a,b,X,Y,W,H)
        local n=b-a+1
        if n==1 then
            local inset=math.min(math.floor(gap/2), math.floor(math.min(W,H)/8))
            local node=order[a]
            out[#out+1]={item=node.item,text=node.text,long=node.long,x=X+inset,y=Y+inset,w=W-2*inset,h=H-2*inset,style=M.hash(node.item.id)}
            return
        end
        local weight=sums[b]-sums[a-1]
        local target=weight*(0.40+0.20*rand())
        local cut=a
        for i=a+1,b-1 do
            if math.abs(sums[i]-sums[a-1]-target)<math.abs(sums[cut]-sums[a-1]-target) then cut=i end
        end
        local fraction=(sums[cut]-sums[a-1])/weight
        if W<=1 and H<=1 then
            -- No alternative without pagination. Preserve the underlying inbox.
            W,H=0,0
            for i=a,b do split(i,i,X,Y,W,H) end
            return
        end
        if W>1 and (H<=1 or W>H*(0.78+0.44*rand())) then
            local left=math.max(1,math.min(W-1,math.floor(W*fraction)))
            split(a,cut,X,Y,left,H); split(cut+1,b,X+left,Y,W-left,H)
        else
            local upper=math.max(1,math.min(H-1,math.floor(H*fraction)))
            split(a,cut,X,Y,W,upper); split(cut+1,b,X,Y+upper,W,H-upper)
        end
    end
    if #order>0 then
        -- Use the full canvas for dense boards, anchoring perimeter cards outward.
        split(1,#order,x,y,w,h)
        if (variant or 0)<2 then
            for _,r in ipairs(out) do
                -- Independent insets break the shared edges without overlaps.
                local spread=(variant or 0)==0 and 1 or .60
                local dx=math.floor(r.w*(.06+.17*rand())*spread)
                local dy=math.floor(r.h*(.07+.18*rand())*spread)
                local bx=r.x+r.w/2<x+w/2 and .13 or .87
                local by=r.y+r.h/2<y+h/2 and .13 or .87
                r.x=r.x+math.floor(dx*bx);r.w=r.w-dx
                r.y=r.y+math.floor(dy*by);r.h=r.h-dy
            end
        end
    end
    return out
end
function M.dismiss(state,id)
    for i,item in ipairs(state.pending) do
        if item.id==id then
            local old=state.undo
            state.undo={item=table.remove(state.pending,i),index=i}
            return function() table.insert(state.pending,i,item); state.undo=old end
        end
    end
end
function M.undo(state)
    local undo=state.undo
    if not undo or not undo.item then return end
    local i=math.min(#state.pending+1,math.max(1,undo.index or 1))
    table.insert(state.pending,i,undo.item); state.undo=nil
    return function() table.remove(state.pending,i);state.undo=undo end
end
return M
