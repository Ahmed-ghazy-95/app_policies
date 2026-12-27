require "import"
import "com.androlua.Http"
import "com.androlua.LuaDialog"
import "android.widget.*"
import "android.view.*"
import "android.content.Context"
import "android.content.Intent"
import "android.net.Uri"
import "android.os.*"
import "android.app.*"
import "java.io.*"
import "java.util.ArrayList"

local context = activity or service
local mainHandler = Handler(Looper.getMainLooper())
local mainDialog = nil

local CURRENT_VERSION = "1.2"
local HOSTS = _G.IR_HOSTS or {
  "https://ahmed-ghazy-95.github.io/app_policies/jieshuo/import-resources/",
  "https://raw.githubusercontent.com/Ahmed-ghazy-95/app_policies/main/jieshuo/import-resources/",
  "https://cdn.jsdelivr.net/gh/Ahmed-ghazy-95/app_policies@main/jieshuo/import-resources/"
}
local PLUGIN_PATH = _G.IR_ADDON_PATH or ""
local updateInProgress = false

local ROOT = "/storage/emulated/0"

local FOLDERS = {
  { path = ROOT .. "/Download", deep = true, label = "التنزيلات" },
  { path = ROOT .. "/Download/Telegram", deep = true, label = "Telegram في التنزيلات" },
  { path = ROOT .. "/Telegram", deep = true, label = "Telegram في وحدة التخزين" },
  { path = ROOT .. "/Android/media/org.telegram.messenger/Telegram", deep = true, label = "Telegram في ميديا" },
  { path = ROOT .. "/Android/media/com.whatsapp/WhatsApp/Documents", deep = true, label = "WhatsApp Documents" },
  { path = ROOT .. "/Android/media/com.whatsapp.w4b/WhatsApp Business/Documents", deep = true, label = "WhatsApp Business Documents" },
  { path = ROOT .. "/Android/media/com.whatsapp/WhatsApp", deep = false, label = "WhatsApp في ميديا" },
  { path = ROOT .. "/解说/Download", deep = true, label = "جيشو / Download" },
  { path = ROOT, deep = false, label = "وحدة التخزين الداخلية" }
}

local EXTENSIONS = { ppk = true, xpk = true, vpk = true }

local SORTS = {
  { id = "new", label = "الأحدث" },
  { id = "old", label = "الأقدم" },
  { id = "nameAsc", label = "الاسم تصاعديًا" },
  { id = "nameDesc", label = "الاسم تنازليًا" },
  { id = "big", label = "الأكبر حجمًا" },
  { id = "small", label = "الأصغر حجمًا" }
}

local currentSort = "new"

function trim(s)
  if s == nil then return "" end
  return tostring(s):gsub("^%s*(.-)%s*$", "%1")
end

function runOnUi(callback)
  mainHandler.post(Runnable({ run = callback }))
end

function showToast(msg)
  runOnUi(function()
    pcall(function() Toast.makeText(context, msg, Toast.LENGTH_SHORT).show() end)
  end)
end

function speakFeedback(message)
  pcall(function() service.postSpeak(0, tostring(message or "")) end)
end

function extensionOf(name)
  local ext = tostring(name or ""):match("%.([%w]+)$")
  if not ext then return "" end
  return ext:lower()
end

function addFile(list, file)
  local name = file.getName()
  local ext = extensionOf(name)
  if not EXTENSIONS[ext] then return end
  table.insert(list, {
    path = file.getAbsolutePath(),
    name = name,
    size = file.length(),
    time = file.lastModified(),
    folder = ""
  })
end

function scanFolder(folder, list, seen)
  local dir = File(folder.path)
  if not dir.exists() then return end
  local function walk(d, depth)
    local files = d.listFiles()
    if not files then return end
    for i = 0, #files - 1 do
      local f = files[i]
      if f.isDirectory() then
        if folder.deep and depth < 6 then
          walk(f, depth + 1)
        end
      else
        local path = f.getAbsolutePath()
        if not seen[path] then
          seen[path] = true
          local before = #list
          addFile(list, f)
          if #list > before then
            list[#list].folder = folder.label
          end
        end
      end
    end
  end
  walk(dir, 0)
end

function scanAll()
  local list = {}
  local seen = {}
  for _, folder in ipairs(FOLDERS) do
    pcall(function() scanFolder(folder, list, seen) end)
  end
  return list
end

function sortList(list, mode)
  local function nameOf(item) return tostring(item.name):lower() end
  table.sort(list, function(a, b)
    if mode == "new" then return a.time > b.time end
    if mode == "old" then return a.time < b.time end
    if mode == "nameAsc" then return nameOf(a) < nameOf(b) end
    if mode == "nameDesc" then return nameOf(a) > nameOf(b) end
    if mode == "big" then return a.size > b.size end
    if mode == "small" then return a.size < b.size end
    return a.time > b.time
  end)
  return list
end

function sizeText(bytes)
  if bytes >= 1048576 then
    return string.format("%.1f ميجا", bytes / 1048576)
  elseif bytes >= 1024 then
    return string.format("%.0f كيلو", bytes / 1024)
  end
  return tostring(bytes) .. " بايت"
end

function dateText(ms)
  local ok, text = pcall(function()
    local fmt = java.text.SimpleDateFormat("yyyy/MM/dd HH:mm")
    return fmt.format(java.util.Date(ms))
  end)
  if ok and text then return tostring(text) end
  return ""
end

function importFile(path)
  local uri = nil
  pcall(function() uri = service.getUriForPath(path) end)
  if not uri then
    pcall(function() uri = Uri.fromFile(File(path)) end)
  end
  if not uri then
    showToast("مش قادر أفتح الملف")
    return false
  end
  local ok = pcall(function()
    local intent = Intent(Intent.ACTION_VIEW)
    intent.setDataAndType(uri, "application/octet-stream")
    intent.addFlags(0x10000000)
    intent.addFlags(1)
    pcall(function() intent.setPackage(service.getPackageName()) end)
    service.startActivity(intent)
  end)
  if not ok then
    ok = pcall(function()
      local intent = Intent(Intent.ACTION_VIEW)
      intent.setDataAndType(uri, "application/octet-stream")
      intent.addFlags(0x10000000)
      context.startActivity(intent)
    end)
  end
  return ok
end

function confirmImport(item)
  local views = {}
  local layout = {
    LinearLayout,
    orientation = "vertical",
    padding = "20dp",
    layout_width = "fill",
    layout_height = "wrap",
    {
      TextView,
      text = "تستورد " .. item.name .. "؟",
      textSize = 16,
      textColor = "#333333",
      paddingBottom = "6dp"
    },
    {
      TextView,
      text = item.folder .. " · " .. sizeText(item.size),
      textSize = 13,
      textColor = "#666666",
      paddingBottom = "16dp"
    },
    {
      LinearLayout,
      orientation = "horizontal",
      layout_width = "fill",
      layout_height = "wrap",
      {
        Button,
        id = "yesBtn",
        text = "استيراد",
        layout_width = "0dp",
        layout_weight = "1",
        padding = "10dp",
        layout_marginRight = "5dp"
      },
      {
        Button,
        id = "noBtn",
        text = "إلغاء",
        layout_width = "0dp",
        layout_weight = "1",
        padding = "10dp",
        layout_marginLeft = "5dp"
      }
    }
  }
  local dlg = LuaDialog(context)
  dlg.setTitle("استيراد")
  dlg.setView(loadlayout(layout, views))
  dlg.setCancelable(true)
  views.yesBtn.onClick = function()
    dlg.dismiss()
    local ok = importFile(item.path)
    if ok then
      showToast("بعتّه لجيشو يستورده")
      speakFeedback("بعت الملف لجيشو")
    else
      showToast("الاستيراد فشل")
      speakFeedback("الاستيراد فشل")
    end
  end
  views.noBtn.onClick = function()
    dlg.dismiss()
  end
  dlg.show()
end

function newerThan(a, b)
  local function parts(v)
    local t = {}
    for n in tostring(v):gmatch("%d+") do table.insert(t, tonumber(n)) end
    return t
  end
  local x, y = parts(a), parts(b)
  for i = 1, math.max(#x, #y) do
    local xi, yi = x[i] or 0, y[i] or 0
    if xi > yi then return true end
    if xi < yi then return false end
  end
  return false
end

function askUpdate(online, newCode)
  runOnUi(function()
    local uviews = {}
    local ulayout = {
      LinearLayout,
      orientation = "vertical",
      padding = "20dp",
      layout_width = "fill",
      layout_height = "wrap",
      {
        TextView,
        text = "النسخة " .. online .. " نزلت. أحدّث دلوقتي؟",
        textSize = 16,
        textColor = "#333333",
        paddingBottom = "16dp"
      },
      {
        LinearLayout,
        orientation = "horizontal",
        layout_width = "fill",
        layout_height = "wrap",
        {
          Button,
          id = "yesBtn",
          text = "تحديث",
          layout_width = "0dp",
          layout_weight = "1",
          padding = "10dp",
          layout_marginRight = "5dp"
        },
        {
          Button,
          id = "noBtn",
          text = "بعدين",
          layout_width = "0dp",
          layout_weight = "1",
          padding = "10dp",
          layout_marginLeft = "5dp"
        }
      }
    }
    local udlg = LuaDialog(context)
    udlg.setTitle("فيه تحديث")
    udlg.setView(loadlayout(ulayout, uviews))
    udlg.setCancelable(true)
    uviews.yesBtn.onClick = function()
      udlg.dismiss()
      performUpdate(newCode, online)
    end
    uviews.noBtn.onClick = function()
      udlg.dismiss()
    end
    udlg.show()
  end)
end

function performUpdate(newCode, online)
  if updateInProgress or PLUGIN_PATH == "" then return end
  updateInProgress = true
  local ok = pcall(function()
    local out = io.open(PLUGIN_PATH, "w")
    out:write(newCode)
    out:close()
  end)
  updateInProgress = false
  if ok and File(PLUGIN_PATH).length() > 500 then
    showToast("اتحدّث للنسخة " .. tostring(online or ""))
    speakFeedback("تم التحديث")
    if mainDialog then pcall(function() mainDialog.dismiss() end) end
    mainHandler.postDelayed(Runnable({
      run = function()
        local func = loadfile(PLUGIN_PATH)
        if func then pcall(func) end
      end
    }), 1200)
  else
    showToast("التحديث فشل")
    speakFeedback("التحديث فشل")
  end
end

function checkUpdate()
  if PLUGIN_PATH == "" or updateInProgress then return end
  local stamp = tostring(os.time())
  local index = 0
  local function nextHost()
    index = index + 1
    local host = HOSTS[index]
    if not host then return end
    Http.get(host .. "version.txt?t=" .. stamp, function(code, response)
      local online = trim(response)
      if code ~= 200 or online == "" or not newerThan(online, CURRENT_VERSION) then
        nextHost()
        return
      end
      Http.get(host .. "main.lua?t=" .. stamp, function(code2, newCode)
        if code2 ~= 200 or not newCode or #newCode < 500 then
          nextHost()
          return
        end
        askUpdate(online, newCode)
      end)
    end)
  end
  nextHost()
end

function showMain()
  local views = {}
  local layout = {
    LinearLayout,
    orientation = "vertical",
    padding = "16dp",
    layout_width = "fill",
    layout_height = "fill",
    {
      TextView,
      text = "استيراد الموارد " .. CURRENT_VERSION,
      textSize = 17,
      textColor = "#333333",
      paddingBottom = "8dp"
    },
    {
      Spinner,
      id = "sortSpin",
      layout_width = "fill",
      layout_height = "wrap",
      layout_marginBottom = "8dp"
    },
    {
      Button,
      id = "scanBtn",
      text = "فحص المجلدات",
      layout_width = "fill",
      layout_height = "wrap",
      padding = "10dp",
      layout_marginBottom = "8dp"
    },
    {
      ScrollView,
      layout_width = "fill",
      layout_height = "0dp",
      layout_weight = "1",
      {
        LinearLayout,
        id = "listLayout",
        orientation = "vertical",
        layout_width = "fill",
        layout_height = "wrap"
      }
    },
    {
      Button,
      id = "exitBtn",
      text = "خروج",
      layout_width = "fill",
      layout_height = "wrap",
      layout_marginTop = "8dp",
      padding = "10dp"
    }
  }

  mainDialog = LuaDialog(context)
  mainDialog.setTitle("استيراد الموارد")
  mainDialog.setView(loadlayout(layout, views))
  mainDialog.setCancelable(true)

  local labels = {}
  for _, s in ipairs(SORTS) do table.insert(labels, s.label) end
  local adapter = ArrayAdapter(context, android.R.layout.simple_spinner_item, labels)
  adapter.setDropDownViewResource(android.R.layout.simple_spinner_dropdown_item)
  views.sortSpin.setAdapter(adapter)
  views.sortSpin.onItemSelectedListener = {
    onItemSelected = function(p, v, pos)
      local chosen = SORTS[pos + 1]
      if chosen then
        currentSort = chosen.id
        if views.scanBtn then
          views.scanBtn.onClick()
        end
      end
    end
  }

  views.scanBtn.onClick = function()
    views.scanBtn.setText("بيفحص…")
    views.scanBtn.setEnabled(false)
    runOnUi(function()
      local list = scanAll()
      sortList(list, currentSort)
      views.listLayout.removeAllViews()
      if #list == 0 then
        local empty = TextView(context)
        empty.setText("مفيش ملفات .ppk أو .xpk أو .vpk في المجلدات دي")
        empty.setTextSize(15)
        views.listLayout.addView(empty)
        speakFeedback("مفيش ملفات")
      else
        for _, item in ipairs(list) do
          local btn = Button(context)
          btn.setText(item.name .. "\n" .. item.folder .. " · " .. sizeText(item.size) .. " · " .. dateText(item.time))
          btn.setTextSize(14)
          btn.setAllCaps(false)
          btn.setOnClickListener({
            onClick = function()
              confirmImport(item)
            end
          })
          views.listLayout.addView(btn)
        end
        speakFeedback("لقيت " .. #list .. " ملف")
      end
      views.scanBtn.setText("فحص المجلدات")
      views.scanBtn.setEnabled(true)
    end)
  end

  views.exitBtn.onClick = function()
    mainDialog.dismiss()
  end

  mainDialog.show()
  views.scanBtn.onClick()
  checkUpdate()
end

runOnUi(showMain)
return true
