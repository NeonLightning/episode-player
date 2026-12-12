local utils=require "mp.utils"
local home=os.getenv("EPISODE_PLAYER_HOME") or os.getenv("HOME") or "/home"
local root=home.."/episodes"
local state_path=home.."/.local/state/episode-player/state.json"
local mode_path=home.."/.local/state/episode-player/random"
local scope_path=home.."/.local/state/episode-player/scope"
local catalog_path="/run/episode-player/catalog.json"
local message_path="/run/episode-player/sidebar-message.json"
local browser_path="/run/episode-player/browser.json"
local help_path="/run/episode-player/hotkey-help.json"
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
local browser_open=false
local browser_folders={}
local browser_folder_index=1
local browser_files={}
local browser_file_index=1
local browser_focus="folders"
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
local function rebuild(folder,preferred,preferred_position)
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
        pending_restore={path=preferred,position=preferred_position~=nil and preferred_position or mp.get_property_number("time-pos",0),paused=mp.get_property_native("pause")}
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
local function browser_write()
    local folder=browser_folders[browser_folder_index] or "/"
    local payload={
        open=browser_open,
        folders=browser_folders,
        folder_index=browser_folder_index,
        files=browser_files,
        file_index=browser_file_index,
        focus=browser_focus,
        folder=folder,
    }
    local tmp=browser_path..".tmp"
    local f=io.open(tmp,"w")
    if not f then return end
    f:write(utils.format_json(payload))
    f:close()
    os.rename(tmp,browser_path)
end
local function browser_refresh_files()
    local folder=browser_folders[browser_folder_index] or "/"
    browser_files={}
    for _,path in ipairs(catalog) do
        if folder_of(path)==folder then table.insert(browser_files,path) end
    end
    table.sort(browser_files,file_sort)
    if #browser_files==0 then browser_file_index=1
    else browser_file_index=math.max(1,math.min(browser_file_index,#browser_files)) end
end
local function browser_close()
    browser_open=false
    browser_write()
    display_message("",1)
end
local function browser_move(delta)
    if not browser_open then return false end
    if browser_focus=="folders" then
        if #browser_folders>0 then
            browser_folder_index=((browser_folder_index-1+delta)%#browser_folders)+1
            browser_file_index=1
            browser_refresh_files()
        end
    elseif #browser_files>0 then
        browser_file_index=((browser_file_index-1+delta)%#browser_files)+1
    end
    browser_write()
    return true
end
local function browser_switch_focus()
    if not browser_open then return false end
    browser_focus=browser_focus=="folders" and "files" or "folders"
    browser_write()
    return true
end
local function browser_open_picker()
    if browser_open then browser_close(); return end
    catalog=read_catalog()
    browser_folders=folders()
    if #browser_folders==0 then display_message("No episode folders found",4); return end
    local current=mp.get_property("path")
    local target=(scope=="all" or scope=="/") and folder_of(current) or scope
    browser_folder_index=1
    for i,folder in ipairs(browser_folders) do
        if folder==target then browser_folder_index=i; break end
    end
    browser_file_index=1
    browser_focus="folders"
    browser_open=true
    browser_refresh_files()
    display_message("",1)
    browser_write()
end
local function browser_play(which)
    if not browser_open then return false end
    local folder=browser_folders[browser_folder_index] or "/"
    local preferred=nil
    if which=="file" then
        preferred=browser_files[browser_file_index]
        if not preferred then return true end
    end
    browser_open=false
    browser_write()
    if mode=="all" then mode="folder"; write_file(mode_path,"folder\n") end
    if preferred then manual_label="File "..title(preferred)
    else manual_label="Folder "..folder end
    if rebuild(folder,preferred,preferred and 0 or nil) then
        display_message(preferred and ("Playing: "..title(preferred)) or ("Playing folder: "..folder),5)
    else
        manual_label=nil
    end
    return true
end
local function browser_right()
    if not browser_open then return false end
    if browser_focus=="folders" then browser_switch_focus()
    else browser_play("file") end
    return true
end
local function browser_left()
    if not browser_open then return false end
    if browser_focus=="files" then browser_switch_focus()
    else browser_play("folder") end
    return true
end
local function write_hotkey_state(payload)
    local tmp=help_path..".tmp"
    local f=io.open(tmp,"w")
    if not f then return end
    f:write(utils.format_json(payload)); f:close(); os.rename(tmp,help_path)
end
local function show_hotkeys()
    local config=read_file("/boot/firmware/episode-player/config.txt") or ""
    local defaults={random="6",next="26",prev="5",playpause="19",newshow="21",allshows="20",folderpicker="16"}
    local function pin(action)
        local value=config:match("^"..action.."=(%d+)") or config:match("\n"..action.."=(%d+)")
        return value or defaults[action]
    end
    display_message("",1)
    write_hotkey_state({
        visible=true,
        bindings={
            {key="UP",gpio=pin("random"),action="Random mode"},
            {key="RIGHT",gpio=pin("next"),action="Next video"},
            {key="LEFT",gpio=pin("prev"),action="Previous video"},
            {key="DOWN",gpio=pin("playpause"),action="Pause / play"},
            {key="N",gpio=pin("newshow"),action="Next show folder"},
            {key="A",gpio=pin("allshows"),action="All / current-folder scope"},
            {key="ESC",gpio=pin("folderpicker"),action="Folder browser"},
        },
    })
end
local function hide_hotkeys()
    write_hotkey_state({visible=false})
end
local function toggle_hotkeys()
    local old=utils.parse_json(read_file(help_path) or "{}") or {}
    if old.visible then hide_hotkeys() else show_hotkeys() end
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
    if browser_move(-1) then return end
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
    if browser_open then browser_close() end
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
    if browser_open then browser_close() end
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
    if browser_open then
        if command=="playlist-next" then browser_right() else browser_left() end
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
    if browser_move(1) then return end
    mp.commandv("cycle","pause")
    display_message(mp.get_property_native("pause") and "Paused" or "Playing",4)
end)
mp.register_script_message("newshow",newshow)
mp.register_script_message("allshows",allshows)
mp.register_script_message("folder-picker",browser_open_picker)
mp.register_script_message("hotkey-help",toggle_hotkeys)
mp.add_forced_key_binding("h", "toggle-hotkeys", toggle_hotkeys)
mp.register_script_message("catalog-updated",function()
    catalog=read_catalog()
    if browser_open then
        local selected=browser_folders[browser_folder_index]
        browser_folders=folders()
        browser_folder_index=1
        for i,folder in ipairs(browser_folders) do
            if folder==selected then browser_folder_index=i; break end
        end
        browser_refresh_files()
        browser_write()
    end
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

