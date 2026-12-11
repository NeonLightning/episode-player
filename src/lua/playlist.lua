local utils=require "mp.utils"
local home=os.getenv("EPISODE_PLAYER_HOME") or os.getenv("HOME") or "/home"
local root=home.."/episodes"
local state_path=home.."/.local/state/episode-player/state.json"
local mode_path=home.."/.local/state/episode-player/random"
local scope_path=home.."/.local/state/episode-player/scope"
local catalog_path="/run/episode-player/catalog.json"
local message_path="/run/episode-player/sidebar-message.json"
local function read_file(path)
    local f=io.open(path,"r")
    if not f then return nil end
    local value=f:read("*a"); f:close()
    return value
end
local function write_file(path,value)
    local f=io.open(path,"w")
    if f then f:write(value); f:close() end
end
local function display_message(text,duration)
    local tmp=message_path..".tmp"
    local f=io.open(tmp,"w")
    if not f then return end
    f:write(utils.format_json({text=text,expires=os.time()+(duration or 4)}))
    f:close()
    os.rename(tmp,message_path)
end
local function read_catalog()
    return utils.parse_json(read_file(catalog_path) or "[]") or {}
end
local catalog=read_catalog()
local saved=utils.parse_json(read_file(state_path) or "{}") or {}
local mode=(read_file(mode_path) or "off"):match("^%s*(.-)%s*$")
if mode=="1" then mode="all" elseif mode=="0" then mode="off" end
if mode~="folder" and mode~="all" then mode="off" end
local scope=(read_file(scope_path) or "all"):gsub("%s+$","")
if scope=="" then scope="all" end
local first_file=true
local manual_label=nil
local pending_notice=nil
local pending_restore=nil
local picker_items=nil
local picker_index=1
math.randomseed(os.time())
local function title(path)
    local name=(path or ""):match("([^/]+)$") or "No episode"
    return name:gsub("%.[^%.]+$","")
end
local function folder_of(path)
    if not path or path:sub(1,#root+1)~=root.."/" then return "/" end
    local parent=path:sub(#root+2):match("^(.*)/[^/]+$")
    return parent and "/"..parent or "/"
end
local function file_sort(a,b)
    local aa=a:match("([^/]+)$") or a
    local bb=b:match("([^/]+)$") or b
    if aa:lower()==bb:lower() then return a:lower()<b:lower() end
    return aa:lower()<bb:lower()
end
local function folders()
    local found={["/"]=true}
    for _,path in ipairs(catalog) do
        local parent=path:sub(#root+2):match("^(.*)/[^/]+$")
        while parent and parent~="" do
            found["/"..parent]=true
            parent=parent:match("^(.*)/[^/]+$")
        end
    end
    local result={}
    for folder in pairs(found) do table.insert(result,folder) end
    table.sort(result,function(a,b) return a:lower()<b:lower() end)
    return result
end
local function subset(folder)
    if folder=="all" or folder=="/" then return catalog end
    local files={}
    local prefix=root..folder.."/"
    for _,path in ipairs(catalog) do
        if path:sub(1,#prefix)==prefix then table.insert(files,path) end
    end
    return files
end
local function active_folder()
    if scope~="all" then return scope end
    return folder_of(mp.get_property("path") or saved.file)
end
local function random_file(previous)
    if #catalog==0 then return nil end
    if mode=="all" then
        local groups={}
        local names={}
        for _,path in ipairs(catalog) do
            local parent=path:match("^(.*)/[^/]+$") or root
            if not groups[parent] then groups[parent]={}; table.insert(names,parent) end
            table.insert(groups[parent],path)
        end
        local group=groups[names[math.random(#names)]]
        local choices={}
        for _,path in ipairs(group) do if path~=previous then table.insert(choices,path) end end
        if #choices==0 then
            for _,path in ipairs(catalog) do if path~=previous then table.insert(choices,path) end end
        end
        if #choices==0 then choices=group end
        return choices[math.random(#choices)]
    end
    local files=subset(active_folder())
    if #files==0 then files=catalog end
    local choices={}
    for _,path in ipairs(files) do if path~=previous then table.insert(choices,path) end end
    if #choices==0 then choices=files end
    return choices[math.random(#choices)]
end
local function append_random_future()
    if mode=="off" then return end
    local playlist=mp.get_property_native("playlist") or {}
    local pos=mp.get_property_number("playlist-pos",0)
    if pos>=#playlist-1 then
        local previous=playlist[#playlist] and playlist[#playlist].filename or mp.get_property("path")
        local next_file=random_file(previous)
        if next_file then mp.commandv("loadfile",next_file,"append") end
    end
end
local function sync_ordered()
    local desired={}
    for _,path in ipairs(subset(scope)) do table.insert(desired,path) end
    if #desired==0 and scope~="all" then
        scope="all"; write_file(scope_path,"all\n")
        for _,path in ipairs(catalog) do table.insert(desired,path) end
    end
    table.sort(desired,file_sort)
    local wanted={}
    for _,path in ipairs(desired) do wanted[path]=true end
    local current=mp.get_property("path")
    local playlist=mp.get_property_native("playlist") or {}
    local seen={}
    for i=#playlist,1,-1 do
        local path=playlist[i].filename
        if path~=current and (not wanted[path] or seen[path]) then
            mp.commandv("playlist-remove",i-1)
        else
            seen[path]=true
        end
    end
    playlist=mp.get_property_native("playlist") or {}
    seen={}
    for _,item in ipairs(playlist) do seen[item.filename]=true end
    for _,path in ipairs(desired) do
        if not seen[path] then mp.commandv("loadfile",path,"append"); seen[path]=true end
    end
    playlist=mp.get_property_native("playlist") or {}
    for target,path in ipairs(desired) do
        for index,item in ipairs(playlist) do
            if item.filename==path then
                if index~=target then
                    mp.commandv("playlist-move",index-1,target-1)
                    table.remove(playlist,index)
                    table.insert(playlist,target,item)
                end
                break
            end
        end
    end
end
local function rebuild(folder,preferred)
    local files={}
    for _,path in ipairs(subset(folder)) do table.insert(files,path) end
    if #files==0 then display_message("No videos in "..folder,4); return false end
    scope=folder
    write_file(scope_path,scope.."\n")
    if preferred then
        local allowed=false
        for _,path in ipairs(files) do if path==preferred then allowed=true; break end end
        if not allowed then preferred=nil end
    end
    if preferred then
        pending_restore={path=preferred,position=mp.get_property_number("time-pos",0),paused=mp.get_property_native("pause")}
    else
        pending_restore=nil
    end
    if mode~="off" then
        local first=preferred or random_file(mp.get_property("path"))
        mp.commandv("loadfile",first,"replace")
        local next_file=random_file(first)
        if next_file then mp.commandv("loadfile",next_file,"append") end
    else
        table.sort(files,file_sort)
        mp.commandv("loadfile",files[1],"replace")
        for i=2,#files do mp.commandv("loadfile",files[i],"append") end
        if preferred then
            for i,path in ipairs(files) do
                if path==preferred then mp.set_property_number("playlist-pos",i-1); break end
            end
        end
    end
    return true
end
local function picker_display()
    if not picker_items or #picker_items==0 then return end
    display_message("Choose folder  "..picker_index.."/"..#picker_items.."\n"..picker_items[picker_index].."\nUp/Down: browse   Right: play   Left: cancel",600)
end
local function picker_close()
    picker_items=nil
    display_message("Folder selection cancelled",3)
end
local function picker_move(delta)
    if not picker_items or #picker_items==0 then return false end
    picker_index=((picker_index-1+delta)%#picker_items)+1
    picker_display()
    return true
end
local function folder_picker()
    if picker_items then picker_close(); return end
    catalog=read_catalog()
    picker_items=folders()
    if #picker_items==0 then picker_items=nil; display_message("No episode folders found",4); return end
    local target=scope
    if target=="all" then target=folder_of(mp.get_property("path")) end
    picker_index=1
    for i,folder in ipairs(picker_items) do
        if folder==target then picker_index=i; break end
    end
    picker_display()
end
local function picker_select()
    if not picker_items then return false end
    local target=picker_items[picker_index]
    picker_items=nil
    if mode=="all" then mode="folder"; write_file(mode_path,"folder\n") end
    manual_label="Folder "..target
    if rebuild(target) then
        display_message("Playing folder: "..target,5)
    else
        manual_label=nil
    end
    return true
end
mp.register_event("file-loaded",function()
    local current=mp.get_property("path")
    if first_file then
        first_file=false
        if mode=="off" and saved.file==current and type(saved.position)=="number" then
            mp.commandv("seek",saved.position,"absolute","exact")
        end
        mp.set_property_native("pause",saved.paused==true)
    elseif pending_restore and current==pending_restore.path then
        mp.commandv("seek",pending_restore.position,"absolute","exact")
        mp.set_property_native("pause",pending_restore.paused)
        pending_restore=nil
    end
    if manual_label then
        display_message(manual_label..": "..title(current),5)
        manual_label=nil
    elseif pending_notice then
        display_message(pending_notice,5)
        pending_notice=nil
    end
    append_random_future()
end)
local function toggle_random()
    if picker_move(-1) then return end
    if mode=="off" then mode="folder"
    elseif mode=="folder" then mode="all"
    else mode="off" end
    write_file(mode_path,mode.."\n")
    mp.commandv("playlist-clear")
    if mode=="off" then sync_ordered()
    else append_random_future() end
    local label=mode=="off" and "Random: off" or (mode=="all" and "Random: all shows" or "Random: folder "..active_folder())
    pending_notice=nil
    display_message(label,5)
end
local function newshow()
    if picker_select() then return end
    catalog=read_catalog()
    local available=folders()
    local current_index=0
    for i,folder in ipairs(available) do if folder==scope then current_index=i; break end end
    if scope=="all" then current_index=1 end
    local next_index=current_index%#available+1
    local next_scope=available[next_index]
    if mode=="all" then mode="folder"; write_file(mode_path,"folder\n") end
    manual_label="Show "..next_scope
    if rebuild(next_scope) then display_message("Show: "..next_scope,5) else manual_label=nil end
end
local function allshows()
    if picker_items then picker_close(); return end
    catalog=read_catalog()
    local current=mp.get_property("path")
    local target=scope=="all" and folder_of(current) or "all"
    if target=="all" and mode=="folder" then
        mode="all"
        write_file(mode_path,"all\n")
    elseif target~="all" and mode=="all" then
        mode="folder"
        write_file(mode_path,"folder\n")
    end
    scope=target
    write_file(scope_path,scope.."\n")
    if mode=="off" then
        sync_ordered()
    else
        mp.commandv("playlist-clear")
        append_random_future()
    end
    local label=scope=="all" and "All shows" or ("Show folder: "..scope)
    if mode~="off" then label=label.." (random)" end
    label=label..": "..title(current)
    display_message(label,5)
end
local function manual_skip(command,label)
    if picker_items then
        if command=="playlist-next" then picker_select() else picker_close() end
        return
    end
    append_random_future()
    manual_label=label
    display_message(label.." episode...",2)
    mp.commandv(command,"force")
end
mp.register_script_message("toggle-random",toggle_random)
mp.register_script_message("next",function() manual_skip("playlist-next","Next") end)
mp.register_script_message("previous",function() manual_skip("playlist-prev","Previous") end)
mp.register_script_message("toggle-pause",function()
    if picker_move(1) then return end
    mp.commandv("cycle","pause")
    display_message(mp.get_property_native("pause") and "Paused" or "Playing",4)
end)
mp.register_script_message("newshow",newshow)
mp.register_script_message("allshows",allshows)
mp.register_script_message("folder-picker",folder_picker)
mp.register_script_message("catalog-updated",function()
    catalog=read_catalog()
    if mode=="off" then sync_ordered()
    else
        local playlist=mp.get_property_native("playlist") or {}
        local current=mp.get_property("path")
        local available={}
        for _,path in ipairs(catalog) do available[path]=true end
        for i=#playlist,1,-1 do
            if playlist[i].filename~=current and not available[playlist[i].filename] then
                mp.commandv("playlist-remove",i-1)
            end
        end
        append_random_future()
    end
end)

