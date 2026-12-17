-- pkg.lua - package manager for MiniOS (disk toolkit)
-- Install: copy to /toolkits/pkg.lua. Adds: pkg.
-- Packages come from the minios-packages repository (index.lua + pkgs/*.lua)
-- and are installed into /packages, where they load automatically at boot.
--   pkg                     list available packages (* installed, ^ update)
--   pkg search <word...>    search package names and descriptions
--   pkg info <name>         details, dependencies and installed version
--   pkg install <name...>   install packages plus missing dependencies
--   pkg remove <name...>    delete installed package files
--   pkg installed           list installed packages with versions
--   pkg outdated            list installed packages with newer versions
--   pkg upgrade [name...]   update outdated packages (all when no name given)
--   pkg update              refresh index and install all available updates
--   pkg source              list package sources (custom + built-in)
--   pkg source add <url>    add a custom package source (tried before built-in)
--   pkg source remove <n|url> | clear
local it=fd("internet")
local BASES={
  "https://raw.githubusercontent.com/zip132sy/minios-packages/main",
  "https://gitee.com/zip132sy/minios-packages/raw/main",
}
local IDX_PATH="/packages/.index"
local SRC_PATH="/packages/.sources"
local UA="MiniOS-Pkg/1.0"
local function TR(en, zh, ...)
  local s = LANG == "zh" and zh or en
  if select("#", ...) > 0 then return string.format(s, ...) end
  return s
end

local function listDir(path)
  local ok,t=pcall(fs.list,path)
  if ok and t then return t end
  return {}
end

local function rd(h)
  local t,k={},0
  while k<200 do
    local c=h.read(4096)
    if c==nil then break end
    if c~=""then t[#t+1]=c k=0 else k=k+1 computer.pullSignal(.1)end
  end
  h.close()
  return table.concat(t)
end

local function stamp()
  local t=type(os)=="table"and os.time and os.time()
  return tostring(t or math.floor(computer.uptime()*1000))
end

local function trim(s)
  return (tostring(s or ""):match("^%s*(.-)%s*$"))
end

local function normBase(u)
  u=trim(u)
  if u==""then return nil end
  if not u:match("^https?://")then return nil end
  u=u:gsub("/+$",""):gsub("/index%.lua$","")
  return u
end

local function hash(s)
  local h=5381
  for i=1,#s do h=(h*33+s:byte(i))%2147483647 end
  return string.format("%x",h)
end

local CUSTOM
local function customSources()
  if CUSTOM then return CUSTOM end
  CUSTOM={}
  local d=R(SRC_PATH)
  if d then
    for line in d:gmatch("[^\n]+")do
      local u=normBase(line)
      if u then
        local dup=false
        for _,x in ipairs(CUSTOM)do if x==u then dup=true break end end
        if not dup then CUSTOM[#CUSTOM+1]=u end
      end
    end
  end
  return CUSTOM
end

local function saveSources()
  if not fs.isDirectory("/packages")then pcall(fs.makeDirectory,"/packages")end
  local t={}
  for _,u in ipairs(customSources())do t[#t+1]=u end
  return V(SRC_PATH,#t>0 and(table.concat(t,"\n").."\n")or"")
end

-- Logical sources: custom sources first, then the official repository (mirrors).
local function sourceList()
  local out={}
  for _,u in ipairs(customSources())do out[#out+1]={id=u,custom=true}end
  out[#out+1]={id="official",custom=false}
  return out
end

local function withQuery(url,ver)
  if not ver then return url end
  local sep=url:find("?",1,true)and"&"or"?"
  return url..sep.."v="..tostring(ver)
end

local function fetchURL(url)
  if not it then return nil end
  local hdrs={["Cache-Control"]="no-cache",["Pragma"]="no-cache",["User-Agent"]=UA}
  local ok,h=pcall(it.request,url,nil,hdrs)
  if not ok or not h then return nil end
  local good=true
  if h.response then
    local o,c=pcall(h.response)
    if o and c and c~=200 then good=false end
  end
  if not good then
    if h.close then pcall(h.close)end
    return nil
  end
  local d=rd(h)
  if d~=""then return d end
end

local function dlBase(base,path,ver)
  return fetchURL(withQuery(base.."/"..(path:gsub("^/+","")),ver))
end

local function dl(path,ver,bases)
  if not it then return nil end
  local seen={}
  for _,b in ipairs(bases or BASES)do
    if b and not seen[b]then
      seen[b]=true
      local d=dlBase(b,path,ver)
      if d then return d end
    end
  end
end

local function idxCachePath(id)
  if id=="official"then return IDX_PATH end
  return "/packages/.idx."..hash(id)
end

local INDEX
local function parseIndex(txt)
  if not txt or txt==""then return nil end
  local f=load(txt,"=index")
  if not f then return nil end
  local ok,t=pcall(f)
  if ok and type(t)=="table"then return t end
end

-- Returns index text, didFetch. Cached text is reused unless refresh is true;
-- when a refresh fails the previous cached copy for that source is kept.
local function sourceIndexText(src,refresh)
  local cp=idxCachePath(src.id)
  local txt
  if not refresh then
    txt=R(cp)
    if txt and txt~=""and parseIndex(txt)then return txt,false end
  end
  local q="i"..stamp()
  local fetched
  if src.custom then
    fetched=dlBase(src.id,"index.lua",q)
  else
    for _,b in ipairs(BASES)do
      fetched=dlBase(b,"index.lua",q)
      if fetched then break end
    end
  end
  if fetched and parseIndex(fetched)then
    if not fs.isDirectory("/packages")then pcall(fs.makeDirectory,"/packages")end
    V(cp,fetched)
    return fetched,true
  end
  if refresh then
    local old=R(cp)
    if old and old~=""and parseIndex(old)then return old,false end
  end
end

local function index(refresh)
  if INDEX and not refresh then return INDEX end
  local merged={}
  local fetched=0
  local gotAny=false
  for _,src in ipairs(sourceList())do
    local txt,did=sourceIndexText(src,refresh)
    if did then fetched=fetched+1 end
    local idx=parseIndex(txt)
    if idx then
      gotAny=true
      for n,e in pairs(idx)do
        if type(e)=="table"and not merged[n]then
          local c={}
          for k,v in pairs(e)do c[k]=v end
          if type(c.deps)=="table"then
            local d={}
            for i,x in ipairs(c.deps)do d[i]=x end
            c.deps=d
          end
          c.source=src.id
          merged[n]=c
        end
      end
    end
  end
  if refresh and fetched==0 then return nil end
  if not gotAny then return nil end
  INDEX=merged
  return INDEX
end

-- Compare dotted versions: returns true when a is older than b.
local function verCmp(a,b)
  a,b=tostring(a or"0"),tostring(b or"0")
  if a==b then return false end
  local function parts(s)
    local t={}
    for x in s:gmatch("%d+")do t[#t+1]=tonumber(x)end
    return t
  end
  local pa,pb=parts(a),parts(b)
  for i=1,math.max(#pa,#pb)do
    local x,y=pa[i]or 0,pb[i]or 0
    if x~=y then return x<y end
  end
  return a<b
end

local function editDist(a,b)
  a,b=a:lower(),b:lower()
  local n,m=#a,#b
  if n==0 then return m end
  if m==0 then return n end
  local prev={}
  for j=0,m do prev[j]=j end
  for i=1,n do
    local cur={[0]=i}
    local ai=a:byte(i)
    for j=1,m do
      local cost=ai==b:byte(j)and 0 or 1
      local d=prev[j]+1
      local ins=cur[j-1]+1
      local sub=prev[j-1]+cost
      if ins<d then d=ins end
      if sub<d then d=sub end
      cur[j]=d
    end
    prev=cur
  end
  return prev[m]
end

local function suggest(name,idx)
  local low=tostring(name):lower()
  local best,bd=nil,99
  for n in pairs(idx)do
    local d=editDist(low,n)
    if d<bd or (d==bd and (not best or n<best))then
      bd=d best=n
    end
  end
  if best and (bd<=2 or (#low>=3 and best:lower():find(low,1,true)))then
    return best
  end
end

local function searchList(idx,terms)
  local res={}
  for n,e in pairs(idx)do
    local dzh=(LANG=="zh" and e.desc_zh)and(" "..tostring(e.desc_zh))or""
    local hay=(n.." "..tostring(e.desc or"")..dzh):lower()
    local ok=true
    for _,q in ipairs(terms)do
      if not hay:find(q,1,true)then ok=false break end
    end
    if ok then
      local nl=n:lower()
      local score=3
      for _,q in ipairs(terms)do
        if nl==q then score=0
        elseif nl:sub(1,#q)==q then score=math.min(score,1)
        elseif nl:find(q,1,true)then score=math.min(score,2)end
      end
      res[#res+1]={n=n,score=score}
    end
  end
  table.sort(res,function(a,b)
    if a.score~=b.score then return a.score<b.score end
    return a.n<b.n
  end)
  return res
end

local function installed(n)
  return R("/packages/"..n..".lua")~=nil
end

local function present(n)
  return installed(n)or R("/toolkits/"..n..".lua")~=nil
end

-- Installed version comes from the .ver sidecar, with the package header
-- comment as fallback so older installs are still recognised.
local function installedVer(n)
  local v=R("/packages/"..n..".ver")
  if v then
    v=v:gsub("%s+","")
    if v~=""then return v end
  end
  local d=R("/packages/"..n..".lua")
  if d then
    local h=d:match("^%-%-%s*[^%s]+%s+(%S+)")
    if h and h:match("^%d")then return h end
  end
end

-- Returns true, installedVer, repoVer when a newer version is available.
local function outdated(n,e)
  if not installed(n)then return false end
  local new=e and e.ver and tostring(e.ver)or""
  if new==""then return false end
  local cur=installedVer(n)
  if not cur then return true,"?",new end
  if verCmp(cur,new)then return true,cur,new end
  return false
end

local function showPkg(n,e)
  local mark=""
  if installed(n)then
    mark=outdated(n,e)and" *^"or" *"
  end
  local desc=(LANG=="zh" and e.desc_zh)or e.desc or""
  W(n.." "..tostring(e.ver or"").." "..tostring(desc)..mark.."\n")
end

local function writeVer(n,e)
  V("/packages/"..n..".ver",tostring(e.ver or"0"))
end

local function resolve(n,idx,order,mark,stack)
  if mark[n]then return true end
  if stack[n]then return false,"cyc "..n end
  stack[n]=true
  local e=idx[n]
  if not e then
    stack[n]=nil
    if present(n)then return true end
    return false,n
  end
  for _,d in ipairs(e.deps or{})do
    local ok,err=resolve(d,idx,order,mark,stack)
    if not ok then stack[n]=nil return false,err end
  end
  stack[n]=nil
  mark[n]=true
  order[#order+1]={name=n,e=e}
  return true
end

-- Resolve targets into dependency order (dependencies first) so updates never
-- load a package before the newer dependency it needs.
local function depOrder(names,idx)
  local order,mark,stack={},{},{}
  for _,n in ipairs(names)do resolve(n,idx,order,mark,stack) end
  return order
end

local function loadFile(path)
  local src=R(path)
  if not src then return false end
  local f=load(src,path)
  if not f then return false end
  local ok=pcall(f)
  return ok
end

local function dlEntry(n,e)
  local ver=tostring(e.ver or"").."-"..stamp()
  local file=trim(e.file or("pkgs/"..n..".lua"))
  if file:match("^https?://")then return fetchURL(withQuery(file,ver))end
  if e.source and e.source~="official"then
    return dlBase(e.source,file,ver)
  end
  return dl(file,ver,BASES)
end

local function installOne(n,e)
  local d=dlEntry(n,e)
  if not d then W(n.." failed\n")return false end
  local path="/packages/"..n..".lua"
  local old=R(path)
  if not V(path,d) then W(n.." ro\n")return false end
  if not loadFile(path) then
    if old then V(path,old)loadFile(path)
    else pcall(fs.remove,path)end
    W(n.." bad\n")
    return false
  end
  writeVer(n,e)
  W(n.." ok\n")
  return true
end

local function ask(q)
  W(q)
  local s=I()or""
  local a=s:match("^%s*(%a)")
  return a and a:lower()=="y"
end

local function checkUpdates(idx)
  local out={}
  for _,f in pairs(listDir("/packages"))do
    local n=f:match("^(.+)%.lua$")
    local e=n and idx[n]
    if e then
      local o,cur,new=outdated(n,e)
      if o then out[#out+1]={name=n,cur=cur,new=new} end
    end
  end
  table.sort(out,function(a,b)return a.name<b.name end)
  return out
end

local function printUpdates(us)
  for _,u in ipairs(us)do
    W(u.name.." "..tostring(u.cur).." -> "..tostring(u.new).."\n")
  end
end

local function doInstall(args)
  if not it then W"nw\n"return end
  local idx=index()
  if not idx then W"nf\n"return end
  local order,mark,stack={},{},{}
  for _,n in ipairs(args)do
    local ok,err=resolve(n,idx,order,mark,stack)
    if not ok then
      local s=suggest(tostring(err),idx)
      W("dep "..tostring(err)..(s and TR(" (%s?)"," (是不是 %s?)",s)or"").."\n")
      return
    end
  end
  local req={}
  for _,n in ipairs(args)do req[n]=true end
  if not fs.isDirectory("/packages")then fs.makeDirectory("/packages")end
  for _,p in ipairs(order)do
    local n=p.name
    if installed(n)then
      local o,cur,new=outdated(n,p.e)
      if o then
        if req[n] then
          W(n.." "..tostring(cur).." -> "..tostring(new).."\n")
          installOne(n,p.e)
        elseif ask(TR("update %s %s -> %s? (y/n) ","更新 %s %s -> %s? (y/n) ",n,tostring(cur),tostring(new)))then
          W(n.." "..tostring(cur).." -> "..tostring(new).."\n")
          installOne(n,p.e)
        else
          W(n.." skip\n")
        end
      else
        W(n.." ok\n")
      end
    else
      installOne(n,p.e)
    end
  end
end

D.pkg=function(a)
  local sub,rest=(a or""):match("^%s*(%S*)%s*(.*)$")
  sub=sub or""
  if sub==""or sub=="list"then
    local idx=index()
    if not idx then
      if it then W"nf\n"else W"nw\n"end
      return
    end
    local pat=rest~=""and rest:lower()or nil
    local names={}
    for n in pairs(idx)do names[#names+1]=n end
    table.sort(names)
    local hit=false
    for _,n in ipairs(names)do
      local e=idx[n]
      local desc=(LANG=="zh" and e.desc_zh)or e.desc or""
      local text=n.." "..tostring(desc)
      if not pat or text:lower():find(pat,1,true)then
        hit=true
        showPkg(n,e)
      end
    end
    if not hit then W"nm\n"end
    return
  end
  if sub=="search"or sub=="find"then
    local idx=index()
    if not idx then
      if it then W"nf\n"else W"nw\n"end
      return
    end
    local terms={}
    for w in rest:gmatch("%S+")do terms[#terms+1]=w:lower() end
    if #terms==0 then W(TR("pkg search word...\n","pkg search 关键词...\n"))return end
    local res=searchList(idx,terms)
    if #res==0 then W"nm\n"return end
    for _,r in ipairs(res)do showPkg(r.n,idx[r.n])end
    return
  end
  if sub=="installed"then
    local hit=false
    for _,f in pairs(listDir("/packages"))do
      local n=f:match("^(.+)%.lua$")
      if n then
        local v=installedVer(n)
        W(n..(v and(" "..v)or"").."\n")
        hit=true
      end
    end
    if not hit then W"nm\n"end
    return
  end
  if sub=="info"then
    local n=rest:match("^%s*(%S+)")
    local idx=n and index()
    local e=idx and n and idx[n]
    if not e then W"nf\n"return end
    W(n.." "..tostring(e.ver or"").."\n")
    W(tostring((LANG=="zh" and e.desc_zh)or e.desc or"").."\n")
    local deps=e.deps or{}
    if #deps>0 then W(TR("deps: %s\n","依赖: %s\n",table.concat(deps," ")))end
    if installed(n)then
      local o,cur,new=outdated(n,e)
      if o then W(TR("installed %s (update %s)\n","已安装 %s (可更新 %s)\n",tostring(cur),tostring(new)))
      else W(TR("installed %s\n","已安装 %s\n",tostring(cur or e.ver or"?")))end
    else W(TR("not installed\n","未安装\n"))end
    if e.source then
      W(TR("source: %s (%s)\n","来源: %s (%s)\n",tostring(e.source),e.source=="official"and TR("built-in","内置")or TR("custom","自定义")))
    end
    return
  end
  if sub=="source"or sub=="sources"or sub=="repo"then
    local ac,arg=rest:match("^%s*(%S*)%s*(.*)$")
    ac=(ac or""):lower()
    arg=arg or""
    if ac==""or ac=="list"then
      local cs=customSources()
      W(TR("Package sources:\n","应用源:\n"))
      if #cs==0 then W(TR("  (no custom sources)\n","  （暂无自定义源）\n"))
      else
        for i,u in ipairs(cs)do W(("%d. [%s] %s\n"):format(i,TR("custom","自定义"),u))end
      end
      W(TR("official (built-in):\n","官方（内置）:\n"))
      for _,b in ipairs(BASES)do W("  - "..b.."\n")end
      return
    end
    if ac=="add"or ac=="set"then
      local u=normBase(arg)
      if not u then W(TR("invalid url (need http:// or https://)\n","无效地址（需要 http:// 或 https://）\n"))return end
      local cs=customSources()
      for _,x in ipairs(cs)do
        if x==u then W(TR("source already exists: ","应用源已存在: ")..u.."\n")return end
      end
      cs[#cs+1]=u
      saveSources()
      INDEX=nil
      local txt=sourceIndexText({id=u,custom=true},true)
      if txt then W(TR("source added: %s (index ok)\n","已添加应用源: %s（索引已更新）\n",u))
      else W(TR("source added: %s (index fetch failed, run pkg update later)\n","已添加应用源: %s（索引获取失败，稍后可运行 pkg update）\n",u))end
      return
    end
    if ac=="remove"or ac=="rm"or ac=="del"then
      local cs=customSources()
      local target=normBase(arg)
      local idx,found=tonumber(arg),nil
      if idx and idx>=1 and idx<=#cs and not arg:match("%.")then
        found=cs[idx]
      elseif target then
        for _,x in ipairs(cs)do if x==target then found=x break end end
      end
      if not found then W(TR("source not found: ","应用源不存在: ")..tostring(arg).."\n")return end
      for i=1,#cs do
        if cs[i]==found then table.remove(cs,i) break end
      end
      saveSources()
      INDEX=nil
      pcall(fs.remove,idxCachePath(found))
      W(TR("source removed: ","已移除应用源: ")..found.."\n")
      return
    end
    if ac=="clear"or ac=="reset"then
      local cs=customSources()
      for _,u in ipairs(cs)do pcall(fs.remove,idxCachePath(u))end
      for i=#cs,1,-1 do cs[i]=nil end
      saveSources()
      INDEX=nil
      W(TR("custom sources cleared\n","已清空自定义应用源\n"))
      return
    end
    W(TR("usage: pkg source [list|add <url>|remove <n|url>|clear]\n","用法: pkg source [list|add <地址>|remove <序号|地址>|clear]\n"))
    return
  end
  if sub=="outdated"or sub=="check"then
    local idx=index()
    if not idx then
      if it then W"nf\n"else W"nw\n"end
      return
    end
    local us=checkUpdates(idx)
    if #us==0 then W(TR("up to date\n","已是最新\n"))else printUpdates(us)end
    return
  end
  if sub=="update"then
    if not it then W"nw\n"return end
    local idx=index(true)
    if not idx then W"nf\n"return end
    W"ok\n"
    local us=checkUpdates(idx)
    if #us==0 then W(TR("up to date\n","已是最新\n"))return end
    printUpdates(us)
    local names={}
    for _,u in ipairs(us)do names[#names+1]=u.name end
    for _,p in ipairs(depOrder(names,idx))do
      if outdated(p.name,p.e)then installOne(p.name,p.e)end
    end
    return
  end
  if sub=="upgrade"or sub=="up"then
    if not it then W"nw\n"return end
    local idx=index()
    if not idx then W"nf\n"return end
    local args={}
    for w in rest:gmatch("%S+")do args[#args+1]=w end
    local targets={}
    if #args==0 then
      targets=checkUpdates(idx)
      if #targets==0 then W(TR("up to date\n","已是最新\n"))return end
      for _,t in ipairs(targets)do t.e=idx[t.name] end
      printUpdates(targets)
    else
      for _,n in ipairs(args)do
        local e=idx[n]
        if not installed(n)or not e then
          W(n.." nf\n")
        else
          local o,cur,new=outdated(n,e)
          if o then
            W(n.." "..tostring(cur).." -> "..tostring(new).."\n")
            targets[#targets+1]={name=n,e=e}
          else
            W(n.." ok\n")
          end
        end
      end
    end
    local names={}
    for _,t in ipairs(targets)do names[#names+1]=t.name end
    for _,p in ipairs(depOrder(names,idx))do
      if outdated(p.name,p.e)then installOne(p.name,p.e)end
    end
    return
  end
  if sub=="install"or sub=="add"then
    local args={}
    for w in rest:gmatch("%S+")do args[#args+1]=w end
    if #args==0 then W(TR("pkg install name...\n","pkg install 包名...\n"))return end
    doInstall(args)
    return
  end
  if sub=="remove"or sub=="rm"or sub=="uninstall"then
    local args={}
    for w in rest:gmatch("%S+")do args[#args+1]=w end
    if #args==0 then W(TR("pkg remove name...\n","pkg remove 包名...\n"))return end
    for _,n in ipairs(args)do
      if installed(n)then
        local ok,r=pcall(fs.remove,"/packages/"..n..".lua")
        if ok and r~=false then
          pcall(fs.remove,"/packages/"..n..".ver")
          W(n.." ok\n")
        else W(n.." ro\n")end
      else W(n.." nf\n")end
    end
    return
  end
  W(TR("pkg [list|search|installed|outdated|info|install|upgrade|remove|update|source]\n","用法: pkg [list|search|installed|outdated|info|install|upgrade|remove|update|source]\n"))
end

-- load already installed packages at boot
for _,f in pairs(listDir("/packages"))do
  if f:match("%.lua$")then pcall(lf,"/packages/"..f)end
end
