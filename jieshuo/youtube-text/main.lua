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
import "android.graphics.Typeface"
import "java.io.*"

local context = activity or service
local mainHandler = Handler(Looper.getMainLooper())
local mainDialog = nil

local CURRENT_VERSION = "1.1"
local VERSION_URL = "https://raw.githubusercontent.com/Ahmed-ghazy-95/app_policies/main/jieshuo/youtube-text/version.txt"
local CODE_URL = "https://raw.githubusercontent.com/Ahmed-ghazy-95/app_policies/main/jieshuo/youtube-text/main.lua"
local PLUGIN_PATH = (function()
  local ok, info = pcall(debug.getinfo, 1, "S")
  if ok and info and info.source then
    local path = info.source:match("^@(.*)$")
    if path then return path end
  end
  return ""
end)()
local updateInProgress = false

pcall(function()
  Http.setConnTimeout(60000)
  Http.setReadTimeout(60000)
end)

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

function videoId(input)
  local text = tostring(input or ""):gsub("%s", "")
  local id = text:match("[?&]v=([%w%-_]+)")
  if not id then id = text:match("youtu%.be/([%w%-_]+)") end
  if not id then id = text:match("/shorts/([%w%-_]+)") end
  if not id then id = text:match("/embed/([%w%-_]+)") end
  if not id then id = text:match("/live/([%w%-_]+)") end
  if not id and text:match("^[%w%-_]+$") and #text == 11 then id = text end
  return id
end

function unescapeText(text)
  local out = tostring(text or "")
  out = out:gsub("\\u0026", "&")
  out = out:gsub("\\/", "/")
  out = out:gsub("&#39;", "'")
  out = out:gsub("&quot;", '"')
  out = out:gsub("&apos;", "'")
  out = out:gsub("&lt;", "<")
  out = out:gsub("&gt;", ">")
  out = out:gsub("&amp;", "&")
  out = out:gsub("\n", " ")
  return out
end

function parseCaptions(body)
  local pieces = {}
  for chunk in body:gmatch("<text[^>]*>(.-)</text>") do
    local cleaned = trim(unescapeText(chunk))
    if #cleaned > 0 then table.insert(pieces, cleaned) end
  end
  if #pieces == 0 then
    for chunk in body:gmatch('"text"%s*:%s*"(.-)"') do
      local cleaned = trim(unescapeText(chunk))
      if #cleaned > 0 then table.insert(pieces, cleaned) end
    end
  end
  if #pieces == 0 then return nil end
  return table.concat(pieces, " ")
end

function extractText(link, callback)
  local id = videoId(link)
  if not id then
    callback(nil, "الرابط مش مفهوم")
    return
  end
  local pageUrl = "https://www.youtube.com/watch?v=" .. id .. "&hl=ar"
  Http.get(pageUrl, function(code, page)
    if code ~= 200 or not page or #page < 200 then
      callback(nil, "مقدرتش أوصل ليوتيوب")
      return
    end
    local base = page:match('"captionTracks":%s*%[.-"baseUrl":"(.-)"')
    if not base then
      base = page:match('"baseUrl":"(https://www%.youtube%.com/api/timedtext[^"]-)"')
    end
    if not base then
      if page:find('"playabilityStatus":%s*{%s*"status":"ERROR"') then
        callback(nil, "الفيديو مش متاح")
      else
        callback(nil, "الفيديو ده مفيهوش نص")
      end
      return
    end
    base = unescapeText(base)
    Http.get(base, function(code2, body)
      if code2 ~= 200 or not body or #body < 10 then
        callback(nil, "مقدرتش أجيب ملف النص")
        return
      end
      local text = parseCaptions(body)
      if not text then
        callback(nil, "الفيديو ده مفيهوش نص")
      else
        callback(text, nil)
      end
    end)
  end)
end

function checkUpdate()
  if VERSION_URL == "" or CODE_URL == "" then return end
  if updateInProgress then return end
  local stamp = tostring(os.time())
  Http.get(VERSION_URL .. "?t=" .. stamp, function(code, response)
    if code ~= 200 or not response then return end
    local online = trim(response)
    if online == "" or online == CURRENT_VERSION then return end
    Http.get(CODE_URL .. "?t=" .. stamp, function(code2, newCode)
      if code2 ~= 200 or not newCode or trim(newCode) == "" then return end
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
          performUpdate(newCode)
        end
        uviews.noBtn.onClick = function()
          udlg.dismiss()
        end
        udlg.show()
      end)
    end)
  end)
end

function performUpdate(newCode)
  if PLUGIN_PATH == "" then
    showToast("مش عارف مكان الإضافة")
    return
  end
  if updateInProgress then return end
  updateInProgress = true
  local tempPath = PLUGIN_PATH .. ".new"
  local ok = false
  local f = io.open(tempPath, "w")
  if f then
    f:write(newCode)
    f:close()
    pcall(function() os.remove(PLUGIN_PATH) end)
    ok = pcall(function() os.rename(tempPath, PLUGIN_PATH) end)
    if not ok then
      local src = io.open(tempPath, "r")
      local dst = io.open(PLUGIN_PATH, "w")
      if src and dst then
        dst:write(src:read("*a"))
        dst:close()
        src:close()
        ok = true
      end
    end
  end
  updateInProgress = false
  if ok then
    showToast("اتحدّث، هيفتح من جديد")
    speakFeedback("تم التحديث")
    if mainDialog then pcall(function() mainDialog.dismiss() end) end
    mainHandler.postDelayed(Runnable({
      run = function()
        local func = loadfile(PLUGIN_PATH)
        if func then pcall(func) end
      end
    }), 1500)
  else
    showToast("التحديث فشل")
    speakFeedback("التحديث فشل")
  end
end

function showMain()
  local views = {}
  local layout = {
    LinearLayout,
    orientation = "vertical",
    padding = "20dp",
    layout_width = "fill",
    layout_height = "fill",
    {
      TextView,
      text = "حط رابط فيديو يوتيوب",
      textSize = 16,
      textColor = "#333333",
      paddingBottom = "8dp"
    },
    {
      EditText,
      id = "linkInput",
      hint = "https://www.youtube.com/watch?v=...",
      layout_width = "fill",
      layout_height = "wrap",
      padding = "10dp"
    },
    {
      Button,
      id = "extractBtn",
      text = "استخراج النص",
      layout_width = "fill",
      layout_height = "wrap",
      layout_marginTop = "10dp",
      padding = "10dp"
    },
    {
      ScrollView,
      layout_width = "fill",
      layout_height = "0dp",
      layout_weight = "1",
      layout_marginTop = "10dp",
      {
        TextView,
        id = "resultText",
        text = "",
        textSize = 15,
        textColor = "#000000",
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
      layout_marginTop = "10dp",
      padding = "10dp"
    }
  }

  mainDialog = LuaDialog(context)
  mainDialog.setTitle("استخراج نص فيديو")
  mainDialog.setView(loadlayout(layout, views))
  mainDialog.setCancelable(true)

  views.extractBtn.onClick = function()
    local link = trim(views.linkInput.getText().toString())
    if link == "" then
      views.resultText.setText("اكتب الرابط الأول")
      speakFeedback("اكتب الرابط الأول")
      return
    end
    views.resultText.setText("بجيب النص…")
    speakFeedback("بجيب النص")
    views.extractBtn.setEnabled(false)
    views.extractBtn.setText("بجيب النص…")
    extractText(link, function(text, err)
      runOnUi(function()
        views.extractBtn.setEnabled(true)
        views.extractBtn.setText("استخراج النص")
        if text then
          views.resultText.setText(text)
          speakFeedback("وصل النص")
        else
          views.resultText.setText(err or "حصل خطأ")
          speakFeedback(err or "حصل خطأ")
        end
      end)
    end)
  end

  views.exitBtn.onClick = function()
    mainDialog.dismiss()
  end

  mainDialog.show()
  checkUpdate()
end

runOnUi(showMain)
return true
