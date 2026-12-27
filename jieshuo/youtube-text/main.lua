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

local context = activity or service
local mainHandler = Handler(Looper.getMainLooper())
local mainDialog = nil

local CURRENT_VERSION = "3.0"
local HOSTS = _G.YT_HOSTS or {
  "https://ahmed-ghazy-95.github.io/app_policies/jieshuo/youtube-text/",
  "https://raw.githubusercontent.com/Ahmed-ghazy-95/app_policies/main/jieshuo/youtube-text/",
  "https://cdn.jsdelivr.net/gh/Ahmed-ghazy-95/app_policies@main/jieshuo/youtube-text/"
}
local PLUGIN_PATH = _G.YT_ADDON_PATH or ""
local updateInProgress = false
local lastReport = ""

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

function jsonExtract(page, key)
  local v = page:match('"' .. key .. '":"(.-)"')
  return v
end

function collectSegments(node, out, depth)
  if type(node) ~= "table" then return end
  depth = depth or 0
  if depth > 12 then return end
  local sn = node["snippet"]
  if type(sn) == "table" and type(sn["runs"]) == "table" then
    local line = {}
    for _, r in ipairs(sn["runs"]) do
      if type(r) == "table" and type(r["text"]) == "string" then
        table.insert(line, r["text"])
      end
    end
    if #line > 0 then table.insert(out, table.concat(line)) end
  end
  for _, v in pairs(node) do
    if type(v) == "table" then collectSegments(v, out, depth + 1) end
  end
end

function transcriptFromPanel(page, done)
  local params = page:match('"getTranscriptEndpoint":%s*{%s*"params":"(.-)"')
  if not params then
    done(nil, "مفيش لوحة نص")
    return
  end
  params = params:gsub("\\u003d", "="):gsub("\\u0026", "&")
  local vis = jsonExtract(page, "visitorData") or ""
  local ver = jsonExtract(page, "INNERTUBE_CLIENT_VERSION") or "2.20240701.00.00"
  local key = jsonExtract(page, "INNERTUBE_API_KEY") or "AIzaSyAO_FJ2SlqU8Q4STEHLGCilw_Y9_11qcW8"
  local payloadTable = {
    context = {
      client = {
        clientName = "WEB",
        clientVersion = ver,
        hl = "ar",
        visitorData = vis
      }
    },
    params = params
  }
  local ok, body = pcall(function() return cjson.encode(payloadTable) end)
  if not ok or not body then
    done(nil, "مقدرتش أبني الطلب")
    return
  end
  local headers = HashMap()
  headers.put("Content-Type", "application/json")
  headers.put("X-Goog-Visitor-Id", vis)
  headers.put("X-Youtube-Client-Name", "1")
  headers.put("X-Youtube-Client-Version", ver)
  Http.post("https://www.youtube.com/youtubei/v1/get_transcript?key=" .. key, body, headers, function(code, content)
    if code ~= 200 or not content then
      done(nil, "لوحة النص: " .. tostring(code))
      return
    end
    local segs = {}
    local okj, data = pcall(function() return cjson.decode(content) end)
    if okj and data then
      collectSegments(data, segs)
    else
      for t in content:gmatch('"snippet":%s*{%s*"runs":%s*%[%s*{%s*"text":"(.-)"') do
        table.insert(segs, t)
      end
    end
    if #segs == 0 then
      done(nil, "لوحة النص: 200 بس فاضية")
    else
      done(table.concat(segs, " "), nil)
    end
  end)
end

function report(lines)
  lastReport = table.concat(lines, "\n")
  return lastReport
end

function extractText(link, callback)
  local id = videoId(link)
  if not id then
    callback(nil, report({ "الرابط مش مفهوم" }))
    return
  end
  local pageUrl = "https://www.youtube.com/watch?v=" .. id .. "&hl=ar"
  Http.get(pageUrl, function(code, page)
    local lines = { "الرابط: " .. id }
    if code ~= 200 or not page or #page < 200 then
      table.insert(lines, "الصفحة: " .. tostring(code) .. " / " .. tostring(page and #page or 0))
      callback(nil, report(lines))
      return
    end
    table.insert(lines, "الصفحة: " .. tostring(code) .. " / " .. #page)
    local base = page:match('"captionTracks":%s*%[.-"baseUrl":"(.-)"')
    if not base then
      table.insert(lines, "فيه ترجمات: لأ")
      if page:find('"playabilityStatus":%s*{%s*"status":"ERROR"') or page:find('"status":"UNPLAYABLE"') then
        table.insert(lines, "الفيديو مش متاح للتحميل من هنا")
      end
      callback(nil, report(lines))
      return
    end
    table.insert(lines, "فيه ترجمات: أيوه")
    base = unescapeText(base)
    if base:sub(1, 1) == "/" then base = "https://www.youtube.com" .. base end
    local function fetchFile(suffix, done)
      Http.get(base .. suffix, function(code2, body)
        local size = body and #body or 0
        table.insert(lines, "ملف النص" .. suffix .. ": " .. tostring(code2) .. " / " .. size)
        if code2 == 200 and body and size > 10 then
          local text = parseCaptions(body)
          if text then
            done(text)
          else
            done(nil)
          end
        else
          done(nil)
        end
      end)
    end
    fetchFile("", function(text)
      if text then
        callback(text, nil)
      else
        fetchFile("&fmt=json3", function(text2)
          if text2 then
            callback(text2, nil)
            return
          end
          transcriptFromPanel(page, function(text3, err3)
            if text3 then
              callback(text3, nil)
            else
              table.insert(lines, err3 or "لوحة النص فشلت")
              callback(nil, report(lines))
            end
          end)
        end)
      end
    end)
  end)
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

function checkUpdate()
  if PLUGIN_PATH == "" then return end
  if updateInProgress then return end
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

function performUpdate(newCode, online)
  if updateInProgress then return end
  updateInProgress = true
  local ok = pcall(function()
    local out = io.open(PLUGIN_PATH, "w")
    out:write(newCode)
    out:close()
  end)
  updateInProgress = false
  if ok and File(PLUGIN_PATH).length() > 500 then
    showToast("اتحدّث للنسخة " .. tostring(online or "") .. "، هيفتح من جديد")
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

function showMain()
  local views = {}
  local layout = {
    LinearLayout,
    orientation = "vertical",
    padding = "18dp",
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
  mainDialog.setTitle("استخراج نص فيديو " .. CURRENT_VERSION)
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
          speakFeedback("مقدرتش أجيب النص")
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
