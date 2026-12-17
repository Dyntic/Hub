local Players = game:GetService("Players")
local Player = Players.LocalPlayer
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local VirtualUser = game:GetService("VirtualUser")
local TextService = game:GetService("TextService")
local HttpService = game:GetService("HttpService")

local function ResolveFont(name, fallback)
  local ok, font = pcall(function()
    return Enum.Font[name]
  end)
  return (ok and font) or fallback
end

local Fonts = {
  Bold = ResolveFont("BuilderSansBold", Enum.Font.SourceSansBold),
  Medium = ResolveFont("BuilderSansMedium", Enum.Font.SourceSansSemibold),
  Regular = ResolveFont("BuilderSans", Enum.Font.SourceSans),
}

local function GetSafeGuiParent()
  if RunService:IsStudio() then
    return Player:WaitForChild("PlayerGui")
  end
  if type(gethui) == "function" then
    local ok, gui = pcall(gethui)
    if ok and typeof(gui) == "Instance" then
      return gui
    end
  end
  if type(cloneref) == "function" then
    local ok, gui = pcall(cloneref, game:GetService("CoreGui"))
    if ok and typeof(gui) == "Instance" then
      return gui
    end
  end
  local ok, coreGui = pcall(function()
    return game:GetService("CoreGui")
  end)
  if ok and coreGui then
    return coreGui
  end
  return Player:WaitForChild("PlayerGui")
end

local TEXT_WIDTH_SAFETY_PAD = 2
local TEXT_HEIGHT_SAFETY_PAD = 2
local TITLE_HEIGHT_SAFETY_PAD = 2
local CARD_PAD_TOP = 9
local CARD_PAD_BOTTOM = 7
local CARD_DEFAULT_GAP = 2
local TEXT_BOUNDS_CACHE_LIMIT = 600

local textBoundsCache = {}
local textBoundsKeys = table.create(TEXT_BOUNDS_CACHE_LIMIT)
local textBoundsCursor = 1
local textBoundsPending = {}
local textBoundsAsyncSupported = true

local function GetFontFace(labelOrFont)
  if typeof(labelOrFont) == "Instance" then
    local ok, face = pcall(function()
      return labelOrFont.FontFace
    end)
    if ok and typeof(face) == "Font" then
      return face
    end
    labelOrFont = labelOrFont.Font
  end
  if typeof(labelOrFont) == "Font" then
    return labelOrFont
  end
  if typeof(labelOrFont) == "EnumItem" then
    local ok, face = pcall(function()
      return Font.fromEnum(labelOrFont)
    end)
    if ok and typeof(face) == "Font" then
      return face
    end
  end
  return nil
end

local function GetFontKey(fontFace, enumFont)
  if typeof(fontFace) == "Font" then
    return tostring(fontFace.Family) .. "|" .. tostring(fontFace.Weight) .. "|" .. tostring(fontFace.Style)
  end
  return tostring(enumFont)
end

local function MakeBoundsCacheKey(text, textSize, fontKey, widthKey, richText)
  return table.concat({
    fontKey,
    tostring(textSize),
    tostring(widthKey),
    richText and "1" or "0",
    text
  }, "\31")
end

-- Evict only the oldest measurement so a busy panel cannot flush the entire cache.
local function CacheBounds(key, bounds)
  if not textBoundsCache[key] then
    local oldest = textBoundsKeys[textBoundsCursor]
    if oldest then textBoundsCache[oldest] = nil end
    textBoundsKeys[textBoundsCursor] = key
    textBoundsCursor = textBoundsCursor % TEXT_BOUNDS_CACHE_LIMIT + 1
  end
  textBoundsCache[key] = bounds
end

local function CountExplicitLines(text)
  if type(text) ~= "string" or text == "" then
    return 0
  end
  local lines = 1
  for _ in string.gmatch(text, "\n") do
    lines += 1
  end
  return lines
end

local function ComputeAdjustedHeight(rawY: number, textSize: number, lineHeight, explicitLines: number, heightBuf)
  local lh = (type(lineHeight) == "number" and lineHeight > 1) and lineHeight or 1
  local baseY = math.ceil(rawY)
  if lh > 1 and (explicitLines > 1 or rawY > (textSize * 1.15)) then
    baseY = math.ceil(rawY * lh)
  end
  local explicitFloor = 0
  if explicitLines > 0 then
    explicitFloor = math.ceil(((explicitLines - 1) * textSize * lh) + textSize)
  end
  return math.max(baseY, explicitFloor) + (heightBuf or TEXT_HEIGHT_SAFETY_PAD)
end

-- Pre-warm BuilderSans font faces so GetTextBoundsAsync resolves cleanly on first use
task.spawn(function()
  for _, fontEnum in pairs(Fonts) do
    local face = GetFontFace(fontEnum)
    if face then
      pcall(function()
        local params = Instance.new("GetTextBoundsParams")
        params.Text = "Warmup"
        params.Font = face
        params.Size = 14
        params.Width = 200
        TextService:GetTextBoundsAsync(params)
      end)
    end
  end
end)

local function MeasureTextSize(text, textSize, font, maxWidth, opts)
  if type(text) ~= "string" or text == "" then
    return Vector2.new(0, 0), true
  end
  local size = tonumber(textSize) or 13
  local widthPad = (opts and opts.widthPadding) or TEXT_WIDTH_SAFETY_PAD
  local heightBuf = (opts and opts.heightBuffer) or TEXT_HEIGHT_SAFETY_PAD
  local lineHeight = (opts and opts.lineHeight) or 1
  local richText = (opts and opts.richText) == true
  local fontFace = (opts and opts.fontFace) or GetFontFace(font)
  local safeWidth = math.max(10, math.floor((maxWidth or 2000) - widthPad))
  local explicitLines = CountExplicitLines(text)
  local fontKey = GetFontKey(fontFace, font)
  local cacheKey = MakeBoundsCacheKey(text, size, fontKey, safeWidth, richText)

  local cached = textBoundsCache[cacheKey]
  if cached then
    local adjY = ComputeAdjustedHeight(cached.Y, size, lineHeight, explicitLines, heightBuf)
    return Vector2.new(math.ceil(cached.X), adjY), true
  end

  local fallbackWidth = math.max(10, math.floor(safeWidth))
  local ok, bounds = pcall(function()
    return TextService:GetTextSize(text, size, font, Vector2.new(fallbackWidth, 10000))
  end)
  if ok and bounds then
    local adjY = ComputeAdjustedHeight(bounds.Y, size, lineHeight, explicitLines, heightBuf)
    return Vector2.new(math.ceil(bounds.X), adjY), false
  end

  local estY = ComputeAdjustedHeight(size * math.max(1, explicitLines), size, lineHeight, explicitLines, heightBuf)
  return Vector2.new(safeWidth, estY), false
end

local function RequestExactTextBounds(text, textSize, font, maxWidth, opts, onDone)
  if not textBoundsAsyncSupported or type(text) ~= "string" or text == "" then
    return
  end
  local size = tonumber(textSize) or 13
  local widthPad = (opts and opts.widthPadding) or TEXT_WIDTH_SAFETY_PAD
  local fontFace = (opts and opts.fontFace) or GetFontFace(font)
  if not fontFace then
    return
  end
  local safeWidth = math.max(10, math.floor((maxWidth or 2000) - widthPad))
  local richText = (opts and opts.richText) == true
  local fontKey = GetFontKey(fontFace, font)
  local cacheKey = MakeBoundsCacheKey(text, size, fontKey, safeWidth, richText)

  if textBoundsCache[cacheKey] then
    return
  end

  local pending = textBoundsPending[cacheKey]
  if pending then
    if type(onDone) == "function" then pending[onDone] = true end
    return
  end
  local waiters = {}
  if type(onDone) == "function" then waiters[onDone] = true end
  textBoundsPending[cacheKey] = waiters

  task.spawn(function()
    local ok, result = pcall(function()
      local params = Instance.new("GetTextBoundsParams")
      params.Text = text
      params.Font = fontFace
      params.Size = size
      params.Width = safeWidth
      if richText then
        pcall(function()
          params.RichText = true
        end)
      end
      return TextService:GetTextBoundsAsync(params)
    end)

    local callbacks = textBoundsPending[cacheKey]
    textBoundsPending[cacheKey] = nil

    if ok and typeof(result) == "Vector2" then
      CacheBounds(cacheKey, result)
      if callbacks then
        for cb in pairs(callbacks) do
          pcall(cb)
        end
      end
    else
      local canCreate = pcall(Instance.new, "GetTextBoundsParams")
      if not canCreate then
        textBoundsAsyncSupported = false
      end
    end
  end)
end

local function ResizeCardItem(itemFrame, titleLabel, contentLabel, opts)
  local scale = (type(opts.uiScale) == "number" and opts.uiScale > 0) and opts.uiScale or nil
  local widthOffset = opts.widthOffset or -64
  local minContentH = opts.minContentHeight or 14
  local contentGap = (opts.contentGap ~= nil) and opts.contentGap or CARD_DEFAULT_GAP
  local minFrameH = opts.minFrameHeight or 0
  local extraHeight = opts.extraHeight or 0
  local fallbackWidth = opts.fallbackWidth or 0
  local topPad = opts.topPadding or CARD_PAD_TOP
  local bottomPad = opts.bottomPadding or CARD_PAD_BOTTOM

  if titleLabel.TextYAlignment ~= Enum.TextYAlignment.Top then
    titleLabel.TextYAlignment = Enum.TextYAlignment.Top
  end
  if contentLabel.TextYAlignment ~= Enum.TextYAlignment.Top then
    contentLabel.TextYAlignment = Enum.TextYAlignment.Top
  end

  local titleText = titleLabel.Text or ""
  local contentText = contentLabel.Text or ""
  if opts.hideWhenEmpty then
    contentLabel.Visible = (contentText ~= "")
  end

  local liveRawX = 0
  if scale then
    if titleLabel.AbsoluteSize.X > 0 then
      liveRawX = titleLabel.AbsoluteSize.X / scale
    end
    if liveRawX <= 10 and contentLabel.Visible and contentLabel.AbsoluteSize.X > 0 then
      liveRawX = contentLabel.AbsoluteSize.X / scale
    end
    if liveRawX <= 10 and itemFrame.AbsoluteSize.X > 0 then
      liveRawX = (itemFrame.AbsoluteSize.X / scale) + widthOffset
    end
  end

  local usedLiveWidth = (liveRawX > 10)
  local rawX = liveRawX
  if not usedLiveWidth then
    if not opts.allowFallbackWidth then
      return false, false, false
    end
    rawX = fallbackWidth
    if rawX <= 10 then
      return false, false, false
    end
  elseif opts.onMeasuredWidth then
    opts.onMeasuredWidth(rawX)
  end

  local minTitleH = math.max(14, (titleLabel.TextSize or 14) + TITLE_HEIGHT_SAFETY_PAD)
  local titleH = minTitleH
  local titleExact = true
  if titleText ~= "" then
    local titleOpts = {
      fontFace = GetFontFace(titleLabel),
      lineHeight = titleLabel.LineHeight,
      richText = titleLabel.RichText,
      widthPadding = TEXT_WIDTH_SAFETY_PAD,
      heightBuffer = TITLE_HEIGHT_SAFETY_PAD
    }
    local bounds, exact = MeasureTextSize(titleText, titleLabel.TextSize, titleLabel.Font, rawX, titleOpts)
    titleExact = exact
    if bounds then
      titleH = math.max(minTitleH, bounds.Y)
    end
    if not exact and opts.onAsyncReady then
      RequestExactTextBounds(titleText, titleLabel.TextSize, titleLabel.Font, rawX, titleOpts, opts.onAsyncReady)
    end
  end
  if type(opts.titleMinExtraY) == "number" and opts.titleMinExtraY > titleH then
    titleH = opts.titleMinExtraY
  end
  if type(opts.titleMaxLiveY) == "number" and opts.titleMaxLiveY > 0 and opts.titleMaxLiveY < titleH then
    local explicitTitleLines = CountExplicitLines(titleText)
    local titleFloor = ComputeAdjustedHeight(0, titleLabel.TextSize or 14, titleLabel.LineHeight or 1, explicitTitleLines, TITLE_HEIGHT_SAFETY_PAD)
    if opts.titleMaxLiveY >= titleFloor then
      titleH = math.max(minTitleH, opts.titleMaxLiveY)
    end
  end

  local contentH = minContentH
  local contentExact = true
  if contentText ~= "" then
    local contentOpts = {
      fontFace = GetFontFace(contentLabel),
      lineHeight = contentLabel.LineHeight,
      richText = contentLabel.RichText,
      widthPadding = TEXT_WIDTH_SAFETY_PAD,
      heightBuffer = TEXT_HEIGHT_SAFETY_PAD
    }
    local bounds, exact = MeasureTextSize(contentText, contentLabel.TextSize, contentLabel.Font, rawX, contentOpts)
    contentExact = exact
    if bounds then
      contentH = math.max(minContentH, bounds.Y)
    end
    if not exact and opts.onAsyncReady then
      RequestExactTextBounds(contentText, contentLabel.TextSize, contentLabel.Font, rawX, contentOpts, opts.onAsyncReady)
    end
    if type(opts.contentMinExtraY) == "number" and opts.contentMinExtraY > contentH then
      contentH = opts.contentMinExtraY
    end
    if type(opts.contentMaxLiveY) == "number" and opts.contentMaxLiveY > 0 and opts.contentMaxLiveY < contentH then
      local explicitContentLines = CountExplicitLines(contentText)
      local contentFloor = ComputeAdjustedHeight(0, contentLabel.TextSize or 13, contentLabel.LineHeight or 1, explicitContentLines, TEXT_HEIGHT_SAFETY_PAD)
      if opts.contentMaxLiveY >= contentFloor then
        contentH = math.max(minContentH, opts.contentMaxLiveY)
      end
    end
  elseif opts.hideWhenEmpty then
    contentH = 0
  end

  local contentY = topPad + titleH + contentGap
  local frameH
  if opts.hideWhenEmpty and contentText == "" then
    frameH = math.max(opts.emptyFrameHeight or minFrameH, topPad + titleH + bottomPad, extraHeight)
  else
    frameH = math.max(minFrameH, contentY + contentH + bottomPad, extraHeight)
  end

  local centerEmpty = (opts.centerTitleWhenEmpty and contentText == "" and titleH <= (minTitleH + 4))
  local titlePos = centerEmpty and UDim2.new(0, 10, 0.5, -math.floor(titleH / 2)) or UDim2.new(0, 10, 0, topPad)
  local titleSize = UDim2.new(1, widthOffset, 0, titleH)
  local contentPos = UDim2.new(0, 10, 0, contentY)
  local contentSize = UDim2.new(1, widthOffset, 0, contentH)

  local changed = (
    titleLabel.Position ~= titlePos
    or titleLabel.Size ~= titleSize
    or contentLabel.Position ~= contentPos
    or contentLabel.Size ~= contentSize
    or itemFrame.Size.Y.Offset ~= frameH
  )
  if not changed then
    return false, usedLiveWidth, (not titleExact or not contentExact)
  end

  titleLabel.Position = titlePos
  titleLabel.Size = titleSize
  contentLabel.Position = contentPos
  contentLabel.Size = contentSize
  itemFrame.Size = UDim2.new(1, 0, 0, frameH)
  return true, usedLiveWidth, (not titleExact or not contentExact)
end

local Custom = {}

local Dyntic_Library = { Unloaded = false }

-- Legacy Roblox IDs stay stable. See IconExplorer.html for artwork credits and licenses.
local FluentIcons = {

		["lucide-accessibility"] = "rbxassetid://10709751939",
		["lucide-activity"] = "rbxassetid://10709752035",
		["lucide-air-vent"] = "rbxassetid://10709752131",
		["lucide-airplay"] = "rbxassetid://10709752254",
		["lucide-alarm-check"] = "rbxassetid://10709752405",
		["lucide-alarm-clock"] = "rbxassetid://10709752630",
		["lucide-alarm-clock-off"] = "rbxassetid://10709752508",
		["lucide-alarm-minus"] = "rbxassetid://10709752732",
		["lucide-alarm-plus"] = "rbxassetid://10709752825",
		["lucide-album"] = "rbxassetid://10709752906",
		["lucide-alert-circle"] = "rbxassetid://10709752996",
		["lucide-alert-octagon"] = "rbxassetid://10709753064",
		["lucide-alert-triangle"] = "rbxassetid://10709753149",
		["lucide-align-center"] = "rbxassetid://10709753570",
		["lucide-align-center-horizontal"] = "rbxassetid://10709753272",
		["lucide-align-center-vertical"] = "rbxassetid://10709753421",
		["lucide-align-end-horizontal"] = "rbxassetid://10709753692",
		["lucide-align-end-vertical"] = "rbxassetid://10709753808",
		["lucide-align-horizontal-distribute-center"] = "rbxassetid://10747779791",
		["lucide-align-horizontal-distribute-end"] = "rbxassetid://10747784534",
		["lucide-align-horizontal-distribute-start"] = "rbxassetid://10709754118",
		["lucide-align-horizontal-justify-center"] = "rbxassetid://10709754204",
		["lucide-align-horizontal-justify-end"] = "rbxassetid://10709754317",
		["lucide-align-horizontal-justify-start"] = "rbxassetid://10709754436",
		["lucide-align-horizontal-space-around"] = "rbxassetid://10709754590",
		["lucide-align-horizontal-space-between"] = "rbxassetid://10709754749",
		["lucide-align-justify"] = "rbxassetid://10709759610",
		["lucide-align-left"] = "rbxassetid://10709759764",
		["lucide-align-right"] = "rbxassetid://10709759895",
		["lucide-align-start-horizontal"] = "rbxassetid://10709760051",
		["lucide-align-start-vertical"] = "rbxassetid://10709760244",
		["lucide-align-vertical-distribute-center"] = "rbxassetid://10709760351",
		["lucide-align-vertical-distribute-end"] = "rbxassetid://10709760434",
		["lucide-align-vertical-distribute-start"] = "rbxassetid://10709760612",
		["lucide-align-vertical-justify-center"] = "rbxassetid://10709760814",
		["lucide-align-vertical-justify-end"] = "rbxassetid://10709761003",
		["lucide-align-vertical-justify-start"] = "rbxassetid://10709761176",
		["lucide-align-vertical-space-around"] = "rbxassetid://10709761324",
		["lucide-align-vertical-space-between"] = "rbxassetid://10709761434",
		["lucide-anchor"] = "rbxassetid://10709761530",
		["lucide-angry"] = "rbxassetid://10709761629",
		["lucide-annoyed"] = "rbxassetid://10709761722",
		["lucide-aperture"] = "rbxassetid://10709761813",
		["lucide-apple"] = "rbxassetid://10709761889",
		["lucide-archive"] = "rbxassetid://10709762233",
		["lucide-archive-restore"] = "rbxassetid://10709762058",
		["lucide-armchair"] = "rbxassetid://10709762327",
		["lucide-arrow-big-down"] = "rbxassetid://10747796644",
		["lucide-arrow-big-left"] = "rbxassetid://10709762574",
		["lucide-arrow-big-right"] = "rbxassetid://10709762727",
		["lucide-arrow-big-up"] = "rbxassetid://10709762879",
		["lucide-arrow-down"] = "rbxassetid://10709767827",
		["lucide-arrow-down-circle"] = "rbxassetid://10709763034",
		["lucide-arrow-down-left"] = "rbxassetid://10709767656",
		["lucide-arrow-down-right"] = "rbxassetid://10709767750",
		["lucide-arrow-left"] = "rbxassetid://10709768114",
		["lucide-arrow-left-circle"] = "rbxassetid://10709767936",
		["lucide-arrow-left-right"] = "rbxassetid://10709768019",
		["lucide-arrow-right"] = "rbxassetid://10709768347",
		["lucide-arrow-right-circle"] = "rbxassetid://10709768226",
		["lucide-arrow-up"] = "rbxassetid://10709768939",
		["lucide-arrow-up-circle"] = "rbxassetid://10709768432",
		["lucide-arrow-up-down"] = "rbxassetid://10709768538",
		["lucide-arrow-up-left"] = "rbxassetid://10709768661",
		["lucide-arrow-up-right"] = "rbxassetid://10709768787",
		["lucide-asterisk"] = "rbxassetid://10709769095",
		["lucide-at-sign"] = "rbxassetid://10709769286",
		["lucide-award"] = "rbxassetid://10709769406",
		["lucide-axe"] = "rbxassetid://10709769508",
		["lucide-axis-3d"] = "rbxassetid://10709769598",
		["lucide-baby"] = "rbxassetid://10709769732",
		["lucide-backpack"] = "rbxassetid://10709769841",
		["lucide-baggage-claim"] = "rbxassetid://10709769935",
		["lucide-banana"] = "rbxassetid://10709770005",
		["lucide-banknote"] = "rbxassetid://10709770178",
		["lucide-bar-chart"] = "rbxassetid://10709773755",
		["lucide-bar-chart-2"] = "rbxassetid://10709770317",
		["lucide-bar-chart-3"] = "rbxassetid://10709770431",
		["lucide-bar-chart-4"] = "rbxassetid://10709770560",
		["lucide-bar-chart-horizontal"] = "rbxassetid://10709773669",
		["lucide-barcode"] = "rbxassetid://10747360675",
		["lucide-baseline"] = "rbxassetid://10709773863",
		["lucide-bath"] = "rbxassetid://10709773963",
		["lucide-battery"] = "rbxassetid://10709774640",
		["lucide-battery-charging"] = "rbxassetid://10709774068",
		["lucide-battery-full"] = "rbxassetid://10709774206",
		["lucide-battery-low"] = "rbxassetid://10709774370",
		["lucide-battery-medium"] = "rbxassetid://10709774513",
		["lucide-beaker"] = "rbxassetid://10709774756",
		["lucide-bed"] = "rbxassetid://10709775036",
		["lucide-bed-double"] = "rbxassetid://10709774864",
		["lucide-bed-single"] = "rbxassetid://10709774968",
		["lucide-beer"] = "rbxassetid://10709775167",
		["lucide-bell"] = "rbxassetid://10709775704",
		["lucide-bell-minus"] = "rbxassetid://10709775241",
		["lucide-bell-off"] = "rbxassetid://10709775320",
		["lucide-bell-plus"] = "rbxassetid://10709775448",
		["lucide-bell-ring"] = "rbxassetid://10709775560",
		["lucide-bike"] = "rbxassetid://10709775894",
		["lucide-binary"] = "rbxassetid://10709776050",
		["lucide-bitcoin"] = "rbxassetid://10709776126",
		["lucide-bluetooth"] = "rbxassetid://10709776655",
		["lucide-bluetooth-connected"] = "rbxassetid://10709776240",
		["lucide-bluetooth-off"] = "rbxassetid://10709776344",
		["lucide-bluetooth-searching"] = "rbxassetid://10709776501",
		["lucide-bold"] = "rbxassetid://10747813908",
		["lucide-bomb"] = "rbxassetid://10709781460",
		["lucide-bone"] = "rbxassetid://10709781605",
		["lucide-book"] = "rbxassetid://10709781824",
		["lucide-book-open"] = "rbxassetid://10709781717",
		["lucide-bookmark"] = "rbxassetid://10709782154",
		["lucide-bookmark-minus"] = "rbxassetid://10709781919",
		["lucide-bookmark-plus"] = "rbxassetid://10709782044",
		["lucide-bot"] = "rbxassetid://10709782230",
		["lucide-box"] = "rbxassetid://10709782497",
		["lucide-box-select"] = "rbxassetid://10709782342",
		["lucide-boxes"] = "rbxassetid://10709782582",
		["lucide-briefcase"] = "rbxassetid://10709782662",
		["lucide-brush"] = "rbxassetid://10709782758",
		["lucide-bug"] = "rbxassetid://10709782845",
		["lucide-building"] = "rbxassetid://10709783051",
		["lucide-building-2"] = "rbxassetid://10709782939",
		["lucide-bus"] = "rbxassetid://10709783137",
		["lucide-cake"] = "rbxassetid://10709783217",
		["lucide-calculator"] = "rbxassetid://10709783311",
		["lucide-calendar"] = "rbxassetid://10709789505",
		["lucide-calendar-check"] = "rbxassetid://10709783474",
		["lucide-calendar-check-2"] = "rbxassetid://10709783392",
		["lucide-calendar-clock"] = "rbxassetid://10709783577",
		["lucide-calendar-days"] = "rbxassetid://10709783673",
		["lucide-calendar-heart"] = "rbxassetid://10709783835",
		["lucide-calendar-minus"] = "rbxassetid://10709783959",
		["lucide-calendar-off"] = "rbxassetid://10709788784",
		["lucide-calendar-plus"] = "rbxassetid://10709788937",
		["lucide-calendar-range"] = "rbxassetid://10709789053",
		["lucide-calendar-search"] = "rbxassetid://10709789200",
		["lucide-calendar-x"] = "rbxassetid://10709789407",
		["lucide-calendar-x-2"] = "rbxassetid://10709789329",
		["lucide-camera"] = "rbxassetid://10709789686",
		["lucide-camera-off"] = "rbxassetid://10747822677",
		["lucide-car"] = "rbxassetid://10709789810",
		["lucide-carrot"] = "rbxassetid://10709789960",
		["lucide-cast"] = "rbxassetid://10709790097",
		["lucide-charge"] = "rbxassetid://10709790202",
		["lucide-check"] = "rbxassetid://10709790644",
		["lucide-check-circle"] = "rbxassetid://10709790387",
		["lucide-check-circle-2"] = "rbxassetid://10709790298",
		["lucide-check-square"] = "rbxassetid://10709790537",
		["lucide-chef-hat"] = "rbxassetid://10709790757",
		["lucide-cherry"] = "rbxassetid://10709790875",
		["lucide-chevron-down"] = "rbxassetid://10709790948",
		["lucide-chevron-first"] = "rbxassetid://10709791015",
		["lucide-chevron-last"] = "rbxassetid://10709791130",
		["lucide-chevron-left"] = "rbxassetid://10709791281",
		["lucide-chevron-right"] = "rbxassetid://10709791437",
		["lucide-chevron-up"] = "rbxassetid://10709791523",
		["lucide-chevrons-down"] = "rbxassetid://10709796864",
		["lucide-chevrons-down-up"] = "rbxassetid://10709791632",
		["lucide-chevrons-left"] = "rbxassetid://10709797151",
		["lucide-chevrons-left-right"] = "rbxassetid://10709797006",
		["lucide-chevrons-right"] = "rbxassetid://10709797382",
		["lucide-chevrons-right-left"] = "rbxassetid://10709797274",
		["lucide-chevrons-up"] = "rbxassetid://10709797622",
		["lucide-chevrons-up-down"] = "rbxassetid://10709797508",
		["lucide-chrome"] = "rbxassetid://10709797725",
		["lucide-circle"] = "rbxassetid://10709798174",
		["lucide-circle-dot"] = "rbxassetid://10709797837",
		["lucide-circle-ellipsis"] = "rbxassetid://10709797985",
		["lucide-circle-slashed"] = "rbxassetid://10709798100",
		["lucide-citrus"] = "rbxassetid://10709798276",
		["lucide-clapperboard"] = "rbxassetid://10709798350",
		["lucide-clipboard"] = "rbxassetid://10709799288",
		["lucide-clipboard-check"] = "rbxassetid://10709798443",
		["lucide-clipboard-copy"] = "rbxassetid://10709798574",
		["lucide-clipboard-edit"] = "rbxassetid://10709798682",
		["lucide-clipboard-list"] = "rbxassetid://10709798792",
		["lucide-clipboard-signature"] = "rbxassetid://10709798890",
		["lucide-clipboard-type"] = "rbxassetid://10709798999",
		["lucide-clipboard-x"] = "rbxassetid://10709799124",
		["lucide-clock"] = "rbxassetid://10709805144",
		["lucide-clock-1"] = "rbxassetid://10709799535",
		["lucide-clock-10"] = "rbxassetid://10709799718",
		["lucide-clock-11"] = "rbxassetid://10709799818",
		["lucide-clock-12"] = "rbxassetid://10709799962",
		["lucide-clock-2"] = "rbxassetid://10709803876",
		["lucide-clock-3"] = "rbxassetid://10709803989",
		["lucide-clock-4"] = "rbxassetid://10709804164",
		["lucide-clock-5"] = "rbxassetid://10709804291",
		["lucide-clock-6"] = "rbxassetid://10709804435",
		["lucide-clock-7"] = "rbxassetid://10709804599",
		["lucide-clock-8"] = "rbxassetid://10709804784",
		["lucide-clock-9"] = "rbxassetid://10709804996",
		["lucide-cloud"] = "rbxassetid://10709806740",
		["lucide-cloud-cog"] = "rbxassetid://10709805262",
		["lucide-cloud-drizzle"] = "rbxassetid://10709805371",
		["lucide-cloud-fog"] = "rbxassetid://10709805477",
		["lucide-cloud-hail"] = "rbxassetid://10709805596",
		["lucide-cloud-lightning"] = "rbxassetid://10709805727",
		["lucide-cloud-moon"] = "rbxassetid://10709805942",
		["lucide-cloud-moon-rain"] = "rbxassetid://10709805838",
		["lucide-cloud-off"] = "rbxassetid://10709806060",
		["lucide-cloud-rain"] = "rbxassetid://10709806277",
		["lucide-cloud-rain-wind"] = "rbxassetid://10709806166",
		["lucide-cloud-snow"] = "rbxassetid://10709806374",
		["lucide-cloud-sun"] = "rbxassetid://10709806631",
		["lucide-cloud-sun-rain"] = "rbxassetid://10709806475",
		["lucide-cloudy"] = "rbxassetid://10709806859",
		["lucide-clover"] = "rbxassetid://10709806995",
		["lucide-code"] = "rbxassetid://10709810463",
		["lucide-code-2"] = "rbxassetid://10709807111",
		["lucide-codepen"] = "rbxassetid://10709810534",
		["lucide-codesandbox"] = "rbxassetid://10709810676",
		["lucide-coffee"] = "rbxassetid://10709810814",
		["lucide-cog"] = "rbxassetid://10709810948",
		["lucide-coins"] = "rbxassetid://10709811110",
		["lucide-columns"] = "rbxassetid://10709811261",
		["lucide-command"] = "rbxassetid://10709811365",
		["lucide-compass"] = "rbxassetid://10709811445",
		["lucide-component"] = "rbxassetid://10709811595",
		["lucide-concierge-bell"] = "rbxassetid://10709811706",
		["lucide-connection"] = "rbxassetid://10747361219",
		["lucide-contact"] = "rbxassetid://10709811834",
		["lucide-contrast"] = "rbxassetid://10709811939",
		["lucide-cookie"] = "rbxassetid://10709812067",
		["lucide-copy"] = "rbxassetid://10709812159",
		["lucide-copyleft"] = "rbxassetid://10709812251",
		["lucide-copyright"] = "rbxassetid://10709812311",
		["lucide-corner-down-left"] = "rbxassetid://10709812396",
		["lucide-corner-down-right"] = "rbxassetid://10709812485",
		["lucide-corner-left-down"] = "rbxassetid://10709812632",
		["lucide-corner-left-up"] = "rbxassetid://10709812784",
		["lucide-corner-right-down"] = "rbxassetid://10709812939",
		["lucide-corner-right-up"] = "rbxassetid://10709813094",
		["lucide-corner-up-left"] = "rbxassetid://10709813185",
		["lucide-corner-up-right"] = "rbxassetid://10709813281",
		["lucide-cpu"] = "rbxassetid://10709813383",
		["lucide-croissant"] = "rbxassetid://10709818125",
		["lucide-crop"] = "rbxassetid://10709818245",
		["lucide-cross"] = "rbxassetid://10709818399",
		["lucide-crosshair"] = "rbxassetid://10709818534",
		["lucide-crown"] = "rbxassetid://10709818626",
		["lucide-cup-soda"] = "rbxassetid://10709818763",
		["lucide-curly-braces"] = "rbxassetid://10709818847",
		["lucide-currency"] = "rbxassetid://10709818931",
		["lucide-database"] = "rbxassetid://10709818996",
		["lucide-delete"] = "rbxassetid://10709819059",
		["lucide-diamond"] = "rbxassetid://10709819149",
		["lucide-dice-1"] = "rbxassetid://10709819266",
		["lucide-dice-2"] = "rbxassetid://10709819361",
		["lucide-dice-3"] = "rbxassetid://10709819508",
		["lucide-dice-4"] = "rbxassetid://10709819670",
		["lucide-dice-5"] = "rbxassetid://10709819801",
		["lucide-dice-6"] = "rbxassetid://10709819896",
		["lucide-dices"] = "rbxassetid://10723343321",
		["lucide-diff"] = "rbxassetid://10723343416",
		["lucide-disc"] = "rbxassetid://10723343537",
		["lucide-divide"] = "rbxassetid://10723343805",
		["lucide-divide-circle"] = "rbxassetid://10723343636",
		["lucide-divide-square"] = "rbxassetid://10723343737",
		["lucide-dollar-sign"] = "rbxassetid://10723343958",
		["lucide-download"] = "rbxassetid://10723344270",
		["lucide-download-cloud"] = "rbxassetid://10723344088",
		["lucide-droplet"] = "rbxassetid://10723344432",
		["lucide-droplets"] = "rbxassetid://10734883356",
		["lucide-drumstick"] = "rbxassetid://10723344737",
		["lucide-edit"] = "rbxassetid://10734883598",
		["lucide-edit-2"] = "rbxassetid://10723344885",
		["lucide-edit-3"] = "rbxassetid://10723345088",
		["lucide-egg"] = "rbxassetid://10723345518",
		["lucide-egg-fried"] = "rbxassetid://10723345347",
		["lucide-electricity"] = "rbxassetid://10723345749",
		["lucide-electricity-off"] = "rbxassetid://10723345643",
		["lucide-equal"] = "rbxassetid://10723345990",
		["lucide-equal-not"] = "rbxassetid://10723345866",
		["lucide-eraser"] = "rbxassetid://10723346158",
		["lucide-euro"] = "rbxassetid://10723346372",
		["lucide-expand"] = "rbxassetid://10723346553",
		["lucide-external-link"] = "rbxassetid://10723346684",
		["lucide-eye"] = "rbxassetid://10723346959",
		["lucide-eye-off"] = "rbxassetid://10723346871",
		["lucide-factory"] = "rbxassetid://10723347051",
		["lucide-fan"] = "rbxassetid://10723354359",
		["lucide-fast-forward"] = "rbxassetid://10723354521",
		["lucide-feather"] = "rbxassetid://10723354671",
		["lucide-figma"] = "rbxassetid://10723354801",
		["lucide-file"] = "rbxassetid://10723374641",
		["lucide-file-archive"] = "rbxassetid://10723354921",
		["lucide-file-audio"] = "rbxassetid://10723355148",
		["lucide-file-audio-2"] = "rbxassetid://10723355026",
		["lucide-file-axis-3d"] = "rbxassetid://10723355272",
		["lucide-file-badge"] = "rbxassetid://10723355622",
		["lucide-file-badge-2"] = "rbxassetid://10723355451",
		["lucide-file-bar-chart"] = "rbxassetid://10723355887",
		["lucide-file-bar-chart-2"] = "rbxassetid://10723355746",
		["lucide-file-box"] = "rbxassetid://10723355989",
		["lucide-file-check"] = "rbxassetid://10723356210",
		["lucide-file-check-2"] = "rbxassetid://10723356100",
		["lucide-file-clock"] = "rbxassetid://10723356329",
		["lucide-file-code"] = "rbxassetid://10723356507",
		["lucide-file-cog"] = "rbxassetid://10723356830",
		["lucide-file-cog-2"] = "rbxassetid://10723356676",
		["lucide-file-diff"] = "rbxassetid://10723357039",
		["lucide-file-digit"] = "rbxassetid://10723357151",
		["lucide-file-down"] = "rbxassetid://10723357322",
		["lucide-file-edit"] = "rbxassetid://10723357495",
		["lucide-file-heart"] = "rbxassetid://10723357637",
		["lucide-file-image"] = "rbxassetid://10723357790",
		["lucide-file-input"] = "rbxassetid://10723357933",
		["lucide-file-json"] = "rbxassetid://10723364435",
		["lucide-file-json-2"] = "rbxassetid://10723364361",
		["lucide-file-key"] = "rbxassetid://10723364605",
		["lucide-file-key-2"] = "rbxassetid://10723364515",
		["lucide-file-line-chart"] = "rbxassetid://10723364725",
		["lucide-file-lock"] = "rbxassetid://10723364957",
		["lucide-file-lock-2"] = "rbxassetid://10723364861",
		["lucide-file-minus"] = "rbxassetid://10723365254",
		["lucide-file-minus-2"] = "rbxassetid://10723365086",
		["lucide-file-output"] = "rbxassetid://10723365457",
		["lucide-file-pie-chart"] = "rbxassetid://10723365598",
		["lucide-file-plus"] = "rbxassetid://10723365877",
		["lucide-file-plus-2"] = "rbxassetid://10723365766",
		["lucide-file-question"] = "rbxassetid://10723365987",
		["lucide-file-scan"] = "rbxassetid://10723366167",
		["lucide-file-search"] = "rbxassetid://10723366550",
		["lucide-file-search-2"] = "rbxassetid://10723366340",
		["lucide-file-signature"] = "rbxassetid://10723366741",
		["lucide-file-spreadsheet"] = "rbxassetid://10723366962",
		["lucide-file-symlink"] = "rbxassetid://10723367098",
		["lucide-file-terminal"] = "rbxassetid://10723367244",
		["lucide-file-text"] = "rbxassetid://10723367380",
		["lucide-file-type"] = "rbxassetid://10723367606",
		["lucide-file-type-2"] = "rbxassetid://10723367509",
		["lucide-file-up"] = "rbxassetid://10723367734",
		["lucide-file-video"] = "rbxassetid://10723373884",
		["lucide-file-video-2"] = "rbxassetid://10723367834",
		["lucide-file-volume"] = "rbxassetid://10723374172",
		["lucide-file-volume-2"] = "rbxassetid://10723374030",
		["lucide-file-warning"] = "rbxassetid://10723374276",
		["lucide-file-x"] = "rbxassetid://10723374544",
		["lucide-file-x-2"] = "rbxassetid://10723374378",
		["lucide-files"] = "rbxassetid://10723374759",
		["lucide-film"] = "rbxassetid://10723374981",
		["lucide-filter"] = "rbxassetid://10723375128",
		["lucide-fingerprint"] = "rbxassetid://10723375250",
		["lucide-flag"] = "rbxassetid://10723375890",
		["lucide-flag-off"] = "rbxassetid://10723375443",
		["lucide-flag-triangle-left"] = "rbxassetid://10723375608",
		["lucide-flag-triangle-right"] = "rbxassetid://10723375727",
		["lucide-flame"] = "rbxassetid://10723376114",
		["lucide-flashlight"] = "rbxassetid://10723376471",
		["lucide-flashlight-off"] = "rbxassetid://10723376365",
		["lucide-flask-conical"] = "rbxassetid://10734883986",
		["lucide-flask-round"] = "rbxassetid://10723376614",
		["lucide-flip-horizontal"] = "rbxassetid://10723376884",
		["lucide-flip-horizontal-2"] = "rbxassetid://10723376745",
		["lucide-flip-vertical"] = "rbxassetid://10723377138",
		["lucide-flip-vertical-2"] = "rbxassetid://10723377026",
		["lucide-flower"] = "rbxassetid://10747830374",
		["lucide-flower-2"] = "rbxassetid://10723377305",
		["lucide-focus"] = "rbxassetid://10723377537",
		["lucide-folder"] = "rbxassetid://10723387563",
		["lucide-folder-archive"] = "rbxassetid://10723384478",
		["lucide-folder-check"] = "rbxassetid://10723384605",
		["lucide-folder-clock"] = "rbxassetid://10723384731",
		["lucide-folder-closed"] = "rbxassetid://10723384893",
		["lucide-folder-cog"] = "rbxassetid://10723385213",
		["lucide-folder-cog-2"] = "rbxassetid://10723385036",
		["lucide-folder-down"] = "rbxassetid://10723385338",
		["lucide-folder-edit"] = "rbxassetid://10723385445",
		["lucide-folder-heart"] = "rbxassetid://10723385545",
		["lucide-folder-input"] = "rbxassetid://10723385721",
		["lucide-folder-key"] = "rbxassetid://10723385848",
		["lucide-folder-lock"] = "rbxassetid://10723386005",
		["lucide-folder-minus"] = "rbxassetid://10723386127",
		["lucide-folder-open"] = "rbxassetid://10723386277",
		["lucide-folder-output"] = "rbxassetid://10723386386",
		["lucide-folder-plus"] = "rbxassetid://10723386531",
		["lucide-folder-search"] = "rbxassetid://10723386787",
		["lucide-folder-search-2"] = "rbxassetid://10723386674",
		["lucide-folder-symlink"] = "rbxassetid://10723386930",
		["lucide-folder-tree"] = "rbxassetid://10723387085",
		["lucide-folder-up"] = "rbxassetid://10723387265",
		["lucide-folder-x"] = "rbxassetid://10723387448",
		["lucide-folders"] = "rbxassetid://10723387721",
		["lucide-form-input"] = "rbxassetid://10723387841",
		["lucide-forward"] = "rbxassetid://10723388016",
		["lucide-frame"] = "rbxassetid://10723394389",
		["lucide-framer"] = "rbxassetid://10723394565",
		["lucide-frown"] = "rbxassetid://10723394681",
		["lucide-fuel"] = "rbxassetid://10723394846",
		["lucide-function-square"] = "rbxassetid://10723395041",
		["lucide-gamepad"] = "rbxassetid://10723395457",
		["lucide-gamepad-2"] = "rbxassetid://10723395215",
		["lucide-gauge"] = "rbxassetid://10723395708",
		["lucide-gavel"] = "rbxassetid://10723395896",
		["lucide-gem"] = "rbxassetid://10723396000",
		["lucide-ghost"] = "rbxassetid://10723396107",
		["lucide-gift"] = "rbxassetid://10723396402",
		["lucide-gift-card"] = "rbxassetid://10723396225",
		["lucide-git-branch"] = "rbxassetid://10723396676",
		["lucide-git-branch-plus"] = "rbxassetid://10723396542",
		["lucide-git-commit"] = "rbxassetid://10723396812",
		["lucide-git-compare"] = "rbxassetid://10723396954",
		["lucide-git-fork"] = "rbxassetid://10723397049",
		["lucide-git-merge"] = "rbxassetid://10723397165",
		["lucide-git-pull-request"] = "rbxassetid://10723397431",
		["lucide-git-pull-request-closed"] = "rbxassetid://10723397268",
		["lucide-git-pull-request-draft"] = "rbxassetid://10734884302",
		["lucide-glass"] = "rbxassetid://10723397788",
		["lucide-glass-2"] = "rbxassetid://10723397529",
		["lucide-glass-water"] = "rbxassetid://10723397678",
		["lucide-glasses"] = "rbxassetid://10723397895",
		["lucide-globe"] = "rbxassetid://10723404337",
		["lucide-globe-2"] = "rbxassetid://10723398002",
		["lucide-grab"] = "rbxassetid://10723404472",
		["lucide-graduation-cap"] = "rbxassetid://10723404691",
		["lucide-grape"] = "rbxassetid://10723404822",
		["lucide-grid"] = "rbxassetid://10723404936",
		["lucide-grip-horizontal"] = "rbxassetid://10723405089",
		["lucide-grip-vertical"] = "rbxassetid://10723405236",
		["lucide-hammer"] = "rbxassetid://10723405360",
		["lucide-hand"] = "rbxassetid://10723405649",
		["lucide-hand-metal"] = "rbxassetid://10723405508",
		["lucide-hard-drive"] = "rbxassetid://10723405749",
		["lucide-hard-hat"] = "rbxassetid://10723405859",
		["lucide-hash"] = "rbxassetid://10723405975",
		["lucide-haze"] = "rbxassetid://10723406078",
		["lucide-headphones"] = "rbxassetid://10723406165",
		["lucide-heart"] = "rbxassetid://10723406885",
		["lucide-heart-crack"] = "rbxassetid://10723406299",
		["lucide-heart-handshake"] = "rbxassetid://10723406480",
		["lucide-heart-off"] = "rbxassetid://10723406662",
		["lucide-heart-pulse"] = "rbxassetid://10723406795",
		["lucide-help-circle"] = "rbxassetid://10723406988",
		["lucide-hexagon"] = "rbxassetid://10723407092",
		["lucide-highlighter"] = "rbxassetid://10723407192",
		["lucide-history"] = "rbxassetid://10723407335",
		["lucide-home"] = "rbxassetid://10723407389",
		["lucide-hourglass"] = "rbxassetid://10723407498",
		["lucide-ice-cream"] = "rbxassetid://10723414308",
		["lucide-image"] = "rbxassetid://10723415040",
		["lucide-image-minus"] = "rbxassetid://10723414487",
		["lucide-image-off"] = "rbxassetid://10723414677",
		["lucide-image-plus"] = "rbxassetid://10723414827",
		["lucide-import"] = "rbxassetid://10723415205",
		["lucide-inbox"] = "rbxassetid://10723415335",
		["lucide-indent"] = "rbxassetid://10723415494",
		["lucide-indian-rupee"] = "rbxassetid://10723415642",
		["lucide-infinity"] = "rbxassetid://10723415766",
		["lucide-info"] = "rbxassetid://10723415903",
		["lucide-inspect"] = "rbxassetid://10723416057",
		["lucide-italic"] = "rbxassetid://10723416195",
		["lucide-japanese-yen"] = "rbxassetid://10723416363",
		["lucide-joystick"] = "rbxassetid://10723416527",
		["lucide-key"] = "rbxassetid://10723416652",
		["lucide-keyboard"] = "rbxassetid://10723416765",
		["lucide-lamp"] = "rbxassetid://10723417513",
		["lucide-lamp-ceiling"] = "rbxassetid://10723416922",
		["lucide-lamp-desk"] = "rbxassetid://10723417016",
		["lucide-lamp-floor"] = "rbxassetid://10723417131",
		["lucide-lamp-wall-down"] = "rbxassetid://10723417240",
		["lucide-lamp-wall-up"] = "rbxassetid://10723417356",
		["lucide-landmark"] = "rbxassetid://10723417608",
		["lucide-languages"] = "rbxassetid://10723417703",
		["lucide-laptop"] = "rbxassetid://10723423881",
		["lucide-laptop-2"] = "rbxassetid://10723417797",
		["lucide-lasso"] = "rbxassetid://10723424235",
		["lucide-lasso-select"] = "rbxassetid://10723424058",
		["lucide-laugh"] = "rbxassetid://10723424372",
		["lucide-layers"] = "rbxassetid://10723424505",
		["lucide-layout"] = "rbxassetid://10723425376",
		["lucide-layout-dashboard"] = "rbxassetid://10723424646",
		["lucide-layout-grid"] = "rbxassetid://10723424838",
		["lucide-layout-list"] = "rbxassetid://10723424963",
		["lucide-layout-template"] = "rbxassetid://10723425187",
		["lucide-leaf"] = "rbxassetid://10723425539",
		["lucide-library"] = "rbxassetid://10723425615",
		["lucide-life-buoy"] = "rbxassetid://10723425685",
		["lucide-lightbulb"] = "rbxassetid://10723425852",
		["lucide-lightbulb-off"] = "rbxassetid://10723425762",
		["lucide-line-chart"] = "rbxassetid://10723426393",
		["lucide-link"] = "rbxassetid://10723426722",
		["lucide-link-2"] = "rbxassetid://10723426595",
		["lucide-link-2-off"] = "rbxassetid://10723426513",
		["lucide-list"] = "rbxassetid://10723433811",
		["lucide-list-checks"] = "rbxassetid://10734884548",
		["lucide-list-end"] = "rbxassetid://10723426886",
		["lucide-list-minus"] = "rbxassetid://10723426986",
		["lucide-list-music"] = "rbxassetid://10723427081",
		["lucide-list-ordered"] = "rbxassetid://10723427199",
		["lucide-list-plus"] = "rbxassetid://10723427334",
		["lucide-list-start"] = "rbxassetid://10723427494",
		["lucide-list-video"] = "rbxassetid://10723427619",
		["lucide-list-x"] = "rbxassetid://10723433655",
		["lucide-loader"] = "rbxassetid://10723434070",
		["lucide-loader-2"] = "rbxassetid://10723433935",
		["lucide-locate"] = "rbxassetid://10723434557",
		["lucide-locate-fixed"] = "rbxassetid://10723434236",
		["lucide-locate-off"] = "rbxassetid://10723434379",
		["lucide-lock"] = "rbxassetid://10723434711",
		["lucide-log-in"] = "rbxassetid://10723434830",
		["lucide-log-out"] = "rbxassetid://10723434906",
		["lucide-luggage"] = "rbxassetid://10723434993",
		["lucide-magnet"] = "rbxassetid://10723435069",
		["lucide-mail"] = "rbxassetid://10734885430",
		["lucide-mail-check"] = "rbxassetid://10723435182",
		["lucide-mail-minus"] = "rbxassetid://10723435261",
		["lucide-mail-open"] = "rbxassetid://10723435342",
		["lucide-mail-plus"] = "rbxassetid://10723435443",
		["lucide-mail-question"] = "rbxassetid://10723435515",
		["lucide-mail-search"] = "rbxassetid://10734884739",
		["lucide-mail-warning"] = "rbxassetid://10734885015",
		["lucide-mail-x"] = "rbxassetid://10734885247",
		["lucide-mails"] = "rbxassetid://10734885614",
		["lucide-map"] = "rbxassetid://10734886202",
		["lucide-map-pin"] = "rbxassetid://10734886004",
		["lucide-map-pin-off"] = "rbxassetid://10734885803",
		["lucide-maximize"] = "rbxassetid://10734886735",
		["lucide-maximize-2"] = "rbxassetid://10734886496",
		["lucide-medal"] = "rbxassetid://10734887072",
		["lucide-megaphone"] = "rbxassetid://10734887454",
		["lucide-megaphone-off"] = "rbxassetid://10734887311",
		["lucide-meh"] = "rbxassetid://10734887603",
		["lucide-menu"] = "rbxassetid://10734887784",
		["lucide-message-circle"] = "rbxassetid://10734888000",
		["lucide-message-square"] = "rbxassetid://10734888228",
		["lucide-mic"] = "rbxassetid://10734888864",
		["lucide-mic-2"] = "rbxassetid://10734888430",
		["lucide-mic-off"] = "rbxassetid://10734888646",
		["lucide-microscope"] = "rbxassetid://10734889106",
		["lucide-microwave"] = "rbxassetid://10734895076",
		["lucide-milestone"] = "rbxassetid://10734895310",
		["lucide-minimize"] = "rbxassetid://10734895698",
		["lucide-minimize-2"] = "rbxassetid://10734895530",
		["lucide-minus"] = "rbxassetid://10734896206",
		["lucide-minus-circle"] = "rbxassetid://10734895856",
		["lucide-minus-square"] = "rbxassetid://10734896029",
		["lucide-monitor"] = "rbxassetid://10734896881",
		["lucide-monitor-off"] = "rbxassetid://10734896360",
		["lucide-monitor-speaker"] = "rbxassetid://10734896512",
		["lucide-moon"] = "rbxassetid://10734897102",
		["lucide-more-horizontal"] = "rbxassetid://10734897250",
		["lucide-more-vertical"] = "rbxassetid://10734897387",
		["lucide-mountain"] = "rbxassetid://10734897956",
		["lucide-mountain-snow"] = "rbxassetid://10734897665",
		["lucide-mouse"] = "rbxassetid://10734898592",
		["lucide-mouse-pointer"] = "rbxassetid://10734898476",
		["lucide-mouse-pointer-2"] = "rbxassetid://10734898194",
		["lucide-mouse-pointer-click"] = "rbxassetid://10734898355",
		["lucide-move"] = "rbxassetid://10734900011",
		["lucide-move-3d"] = "rbxassetid://10734898756",
		["lucide-move-diagonal"] = "rbxassetid://10734899164",
		["lucide-move-diagonal-2"] = "rbxassetid://10734898934",
		["lucide-move-horizontal"] = "rbxassetid://10734899414",
		["lucide-move-vertical"] = "rbxassetid://10734899821",
		["lucide-music"] = "rbxassetid://10734905958",
		["lucide-music-2"] = "rbxassetid://10734900215",
		["lucide-music-3"] = "rbxassetid://10734905665",
		["lucide-music-4"] = "rbxassetid://10734905823",
		["lucide-navigation"] = "rbxassetid://10734906744",
		["lucide-navigation-2"] = "rbxassetid://10734906332",
		["lucide-navigation-2-off"] = "rbxassetid://10734906144",
		["lucide-navigation-off"] = "rbxassetid://10734906580",
		["lucide-network"] = "rbxassetid://10734906975",
		["lucide-newspaper"] = "rbxassetid://10734907168",
		["lucide-octagon"] = "rbxassetid://10734907361",
		["lucide-option"] = "rbxassetid://10734907649",
		["lucide-outdent"] = "rbxassetid://10734907933",
		["lucide-package"] = "rbxassetid://10734909540",
		["lucide-package-2"] = "rbxassetid://10734908151",
		["lucide-package-check"] = "rbxassetid://10734908384",
		["lucide-package-minus"] = "rbxassetid://10734908626",
		["lucide-package-open"] = "rbxassetid://10734908793",
		["lucide-package-plus"] = "rbxassetid://10734909016",
		["lucide-package-search"] = "rbxassetid://10734909196",
		["lucide-package-x"] = "rbxassetid://10734909375",
		["lucide-paint-bucket"] = "rbxassetid://10734909847",
		["lucide-paintbrush"] = "rbxassetid://10734910187",
		["lucide-paintbrush-2"] = "rbxassetid://10734910030",
		["lucide-palette"] = "rbxassetid://10734910430",
		["lucide-palmtree"] = "rbxassetid://10734910680",
		["lucide-paperclip"] = "rbxassetid://10734910927",
		["lucide-party-popper"] = "rbxassetid://10734918735",
		["lucide-pause"] = "rbxassetid://10734919336",
		["lucide-pause-circle"] = "rbxassetid://10735024209",
		["lucide-pause-octagon"] = "rbxassetid://10734919143",
		["lucide-pen-tool"] = "rbxassetid://10734919503",
		["lucide-pencil"] = "rbxassetid://10734919691",
		["lucide-percent"] = "rbxassetid://10734919919",
		["lucide-person-standing"] = "rbxassetid://10734920149",
		["lucide-phone"] = "rbxassetid://10734921524",
		["lucide-phone-call"] = "rbxassetid://10734920305",
		["lucide-phone-forwarded"] = "rbxassetid://10734920508",
		["lucide-phone-incoming"] = "rbxassetid://10734920694",
		["lucide-phone-missed"] = "rbxassetid://10734920845",
		["lucide-phone-off"] = "rbxassetid://10734921077",
		["lucide-phone-outgoing"] = "rbxassetid://10734921288",
		["lucide-pie-chart"] = "rbxassetid://10734921727",
		["lucide-piggy-bank"] = "rbxassetid://10734921935",
		["lucide-pin"] = "rbxassetid://10734922324",
		["lucide-pin-off"] = "rbxassetid://10734922180",
		["lucide-pipette"] = "rbxassetid://10734922497",
		["lucide-pizza"] = "rbxassetid://10734922774",
		["lucide-plane"] = "rbxassetid://10734922971",
		["lucide-play"] = "rbxassetid://10734923549",
		["lucide-play-circle"] = "rbxassetid://10734923214",
		["lucide-plus"] = "rbxassetid://10734924532",
		["lucide-plus-circle"] = "rbxassetid://10734923868",
		["lucide-plus-square"] = "rbxassetid://10734924219",
		["lucide-podcast"] = "rbxassetid://10734929553",
		["lucide-pointer"] = "rbxassetid://10734929723",
		["lucide-pound-sterling"] = "rbxassetid://10734929981",
		["lucide-power"] = "rbxassetid://10734930466",
		["lucide-power-off"] = "rbxassetid://10734930257",
		["lucide-printer"] = "rbxassetid://10734930632",
		["lucide-puzzle"] = "rbxassetid://10734930886",
		["lucide-quote"] = "rbxassetid://10734931234",
		["lucide-radio"] = "rbxassetid://10734931596",
		["lucide-radio-receiver"] = "rbxassetid://10734931402",
		["lucide-rectangle-horizontal"] = "rbxassetid://10734931777",
		["lucide-rectangle-vertical"] = "rbxassetid://10734932081",
		["lucide-recycle"] = "rbxassetid://10734932295",
		["lucide-redo"] = "rbxassetid://10734932822",
		["lucide-redo-2"] = "rbxassetid://10734932586",
		["lucide-refresh-ccw"] = "rbxassetid://10734933056",
		["lucide-refresh-cw"] = "rbxassetid://10734933222",
		["lucide-refrigerator"] = "rbxassetid://10734933465",
		["lucide-regex"] = "rbxassetid://10734933655",
		["lucide-repeat"] = "rbxassetid://10734933966",
		["lucide-repeat-1"] = "rbxassetid://10734933826",
		["lucide-reply"] = "rbxassetid://10734934252",
		["lucide-reply-all"] = "rbxassetid://10734934132",
		["lucide-rewind"] = "rbxassetid://10734934347",
		["lucide-rocket"] = "rbxassetid://10734934585",
		["lucide-rocking-chair"] = "rbxassetid://10734939942",
		["lucide-rotate-3d"] = "rbxassetid://10734940107",
		["lucide-rotate-ccw"] = "rbxassetid://10734940376",
		["lucide-rotate-cw"] = "rbxassetid://10734940654",
		["lucide-rss"] = "rbxassetid://10734940825",
		["lucide-ruler"] = "rbxassetid://10734941018",
		["lucide-russian-ruble"] = "rbxassetid://10734941199",
		["lucide-sailboat"] = "rbxassetid://10734941354",
		["lucide-save"] = "rbxassetid://10734941499",
		["lucide-scale"] = "rbxassetid://10734941912",
		["lucide-scale-3d"] = "rbxassetid://10734941739",
		["lucide-scaling"] = "rbxassetid://10734942072",
		["lucide-scan"] = "rbxassetid://10734942565",
		["lucide-scan-face"] = "rbxassetid://10734942198",
		["lucide-scan-line"] = "rbxassetid://10734942351",
		["lucide-scissors"] = "rbxassetid://10734942778",
		["lucide-screen-share"] = "rbxassetid://10734943193",
		["lucide-screen-share-off"] = "rbxassetid://10734942967",
		["lucide-scroll"] = "rbxassetid://10734943448",
		["lucide-search"] = "rbxassetid://10734943674",
		["lucide-send"] = "rbxassetid://10734943902",
		["lucide-separator-horizontal"] = "rbxassetid://10734944115",
		["lucide-separator-vertical"] = "rbxassetid://10734944326",
		["lucide-server"] = "rbxassetid://10734949856",
		["lucide-server-cog"] = "rbxassetid://10734944444",
		["lucide-server-crash"] = "rbxassetid://10734944554",
		["lucide-server-off"] = "rbxassetid://10734944668",
		["lucide-settings"] = "rbxassetid://10734950309",
		["lucide-settings-2"] = "rbxassetid://10734950020",
		["lucide-share"] = "rbxassetid://10734950813",
		["lucide-share-2"] = "rbxassetid://10734950553",
		["lucide-sheet"] = "rbxassetid://10734951038",
		["lucide-shield"] = "rbxassetid://10734951847",
		["lucide-shield-alert"] = "rbxassetid://10734951173",
		["lucide-shield-check"] = "rbxassetid://10734951367",
		["lucide-shield-close"] = "rbxassetid://10734951535",
		["lucide-shield-off"] = "rbxassetid://10734951684",
		["lucide-shirt"] = "rbxassetid://10734952036",
		["lucide-shopping-bag"] = "rbxassetid://10734952273",
		["lucide-shopping-cart"] = "rbxassetid://10734952479",
		["lucide-shovel"] = "rbxassetid://10734952773",
		["lucide-shower-head"] = "rbxassetid://10734952942",
		["lucide-shrink"] = "rbxassetid://10734953073",
		["lucide-shrub"] = "rbxassetid://10734953241",
		["lucide-shuffle"] = "rbxassetid://10734953451",
		["lucide-sidebar"] = "rbxassetid://10734954301",
		["lucide-sidebar-close"] = "rbxassetid://10734953715",
		["lucide-sidebar-open"] = "rbxassetid://10734954000",
		["lucide-sigma"] = "rbxassetid://10734954538",
		["lucide-signal"] = "rbxassetid://10734961133",
		["lucide-signal-high"] = "rbxassetid://10734954807",
		["lucide-signal-low"] = "rbxassetid://10734955080",
		["lucide-signal-medium"] = "rbxassetid://10734955336",
		["lucide-signal-zero"] = "rbxassetid://10734960878",
		["lucide-siren"] = "rbxassetid://10734961284",
		["lucide-skip-back"] = "rbxassetid://10734961526",
		["lucide-skip-forward"] = "rbxassetid://10734961809",
		["lucide-skull"] = "rbxassetid://10734962068",
		["lucide-slack"] = "rbxassetid://10734962339",
		["lucide-slash"] = "rbxassetid://10734962600",
		["lucide-slice"] = "rbxassetid://10734963024",
		["lucide-sliders"] = "rbxassetid://10734963400",
		["lucide-sliders-horizontal"] = "rbxassetid://10734963191",
		["lucide-smartphone"] = "rbxassetid://10734963940",
		["lucide-smartphone-charging"] = "rbxassetid://10734963671",
		["lucide-smile"] = "rbxassetid://10734964441",
		["lucide-smile-plus"] = "rbxassetid://10734964188",
		["lucide-snowflake"] = "rbxassetid://10734964600",
		["lucide-sofa"] = "rbxassetid://10734964852",
		["lucide-sort-asc"] = "rbxassetid://10734965115",
		["lucide-sort-desc"] = "rbxassetid://10734965287",
		["lucide-speaker"] = "rbxassetid://10734965419",
		["lucide-sprout"] = "rbxassetid://10734965572",
		["lucide-square"] = "rbxassetid://10734965702",
		["lucide-star"] = "rbxassetid://10734966248",
		["lucide-star-half"] = "rbxassetid://10734965897",
		["lucide-star-off"] = "rbxassetid://10734966097",
		["lucide-stethoscope"] = "rbxassetid://10734966384",
		["lucide-sticker"] = "rbxassetid://10734972234",
		["lucide-sticky-note"] = "rbxassetid://10734972463",
		["lucide-stop-circle"] = "rbxassetid://10734972621",
		["lucide-stretch-horizontal"] = "rbxassetid://10734972862",
		["lucide-stretch-vertical"] = "rbxassetid://10734973130",
		["lucide-strikethrough"] = "rbxassetid://10734973290",
		["lucide-subscript"] = "rbxassetid://10734973457",
		["lucide-sun"] = "rbxassetid://10734974297",
		["lucide-sun-dim"] = "rbxassetid://10734973645",
		["lucide-sun-medium"] = "rbxassetid://10734973778",
		["lucide-sun-moon"] = "rbxassetid://10734973999",
		["lucide-sun-snow"] = "rbxassetid://10734974130",
		["lucide-sunrise"] = "rbxassetid://10734974522",
		["lucide-sunset"] = "rbxassetid://10734974689",
		["lucide-superscript"] = "rbxassetid://10734974850",
		["lucide-swiss-franc"] = "rbxassetid://10734975024",
		["lucide-switch-camera"] = "rbxassetid://10734975214",
		["lucide-sword"] = "rbxassetid://10734975486",
		["lucide-swords"] = "rbxassetid://10734975692",
		["lucide-syringe"] = "rbxassetid://10734975932",
		["lucide-table"] = "rbxassetid://10734976230",
		["lucide-table-2"] = "rbxassetid://10734976097",
		["lucide-tablet"] = "rbxassetid://10734976394",
		["lucide-tag"] = "rbxassetid://10734976528",
		["lucide-tags"] = "rbxassetid://10734976739",
		["lucide-target"] = "rbxassetid://10734977012",
		["lucide-tent"] = "rbxassetid://10734981750",
		["lucide-terminal"] = "rbxassetid://10734982144",
		["lucide-terminal-square"] = "rbxassetid://10734981995",
		["lucide-text-cursor"] = "rbxassetid://10734982395",
		["lucide-text-cursor-input"] = "rbxassetid://10734982297",
		["lucide-thermometer"] = "rbxassetid://10734983134",
		["lucide-thermometer-snowflake"] = "rbxassetid://10734982571",
		["lucide-thermometer-sun"] = "rbxassetid://10734982771",
		["lucide-thumbs-down"] = "rbxassetid://10734983359",
		["lucide-thumbs-up"] = "rbxassetid://10734983629",
		["lucide-ticket"] = "rbxassetid://10734983868",
		["lucide-timer"] = "rbxassetid://10734984606",
		["lucide-timer-off"] = "rbxassetid://10734984138",
		["lucide-timer-reset"] = "rbxassetid://10734984355",
		["lucide-toggle-left"] = "rbxassetid://10734984834",
		["lucide-toggle-right"] = "rbxassetid://10734985040",
		["lucide-tornado"] = "rbxassetid://10734985247",
		["lucide-toy-brick"] = "rbxassetid://10747361919",
		["lucide-train"] = "rbxassetid://10747362105",
		["lucide-trash"] = "rbxassetid://10747362393",
		["lucide-trash-2"] = "rbxassetid://10747362241",
		["lucide-tree-deciduous"] = "rbxassetid://10747362534",
		["lucide-tree-pine"] = "rbxassetid://10747362748",
		["lucide-trees"] = "rbxassetid://10747363016",
		["lucide-trending-down"] = "rbxassetid://10747363205",
		["lucide-trending-up"] = "rbxassetid://10747363465",
		["lucide-triangle"] = "rbxassetid://10747363621",
		["lucide-trophy"] = "rbxassetid://10747363809",
		["lucide-truck"] = "rbxassetid://10747364031",
		["lucide-tv"] = "rbxassetid://10747364593",
		["lucide-tv-2"] = "rbxassetid://10747364302",
		["lucide-type"] = "rbxassetid://10747364761",
		["lucide-umbrella"] = "rbxassetid://10747364971",
		["lucide-underline"] = "rbxassetid://10747365191",
		["lucide-undo"] = "rbxassetid://10747365484",
		["lucide-undo-2"] = "rbxassetid://10747365359",
		["lucide-unlink"] = "rbxassetid://10747365771",
		["lucide-unlink-2"] = "rbxassetid://10747397871",
		["lucide-unlock"] = "rbxassetid://10747366027",
		["lucide-upload"] = "rbxassetid://10747366434",
		["lucide-upload-cloud"] = "rbxassetid://10747366266",
		["lucide-usb"] = "rbxassetid://10747366606",
		["lucide-user"] = "rbxassetid://10747373176",
		["lucide-user-check"] = "rbxassetid://10747371901",
		["lucide-user-cog"] = "rbxassetid://10747372167",
		["lucide-user-minus"] = "rbxassetid://10747372346",
		["lucide-user-plus"] = "rbxassetid://10747372702",
		["lucide-user-x"] = "rbxassetid://10747372992",
		["lucide-users"] = "rbxassetid://10747373426",
		["lucide-utensils"] = "rbxassetid://10747373821",
		["lucide-utensils-crossed"] = "rbxassetid://10747373629",
		["lucide-venetian-mask"] = "rbxassetid://10747374003",
		["lucide-verified"] = "rbxassetid://10747374131",
		["lucide-vibrate"] = "rbxassetid://10747374489",
		["lucide-vibrate-off"] = "rbxassetid://10747374269",
		["lucide-video"] = "rbxassetid://10747374938",
		["lucide-video-off"] = "rbxassetid://10747374721",
		["lucide-view"] = "rbxassetid://10747375132",
		["lucide-voicemail"] = "rbxassetid://10747375281",
		["lucide-volume"] = "rbxassetid://10747376008",
		["lucide-volume-1"] = "rbxassetid://10747375450",
		["lucide-volume-2"] = "rbxassetid://10747375679",
		["lucide-volume-x"] = "rbxassetid://10747375880",
		["lucide-wallet"] = "rbxassetid://10747376205",
		["lucide-wand"] = "rbxassetid://10747376565",
		["lucide-wand-2"] = "rbxassetid://10747376349",
		["lucide-watch"] = "rbxassetid://10747376722",
		["lucide-waves"] = "rbxassetid://10747376931",
		["lucide-webcam"] = "rbxassetid://10747381992",
		["lucide-wifi"] = "rbxassetid://10747382504",
		["lucide-wifi-off"] = "rbxassetid://10747382268",
		["lucide-wind"] = "rbxassetid://10747382750",
		["lucide-wrap-text"] = "rbxassetid://10747383065",
		["lucide-wrench"] = "rbxassetid://10747383470",
		["lucide-x"] = "rbxassetid://10747384394",
		["lucide-x-circle"] = "rbxassetid://10747383819",
		["lucide-x-octagon"] = "rbxassetid://10747384037",
		["lucide-x-square"] = "rbxassetid://10747384217",
		["lucide-zoom-in"] = "rbxassetid://10747384552",
		["lucide-zoom-out"] = "rbxassetid://10747384679",

		-- Added in 3.10.0. Roblox image IDs from icons.rest.
		["lucide-a-arrow-down"] = "rbxassetid://87834851353233",
		["lucide-a-arrow-up"] = "rbxassetid://89385437396694",
		["lucide-a-large-small"] = "rbxassetid://73183249747960",
		["lucide-activity-square"] = "rbxassetid://126953951117387",
		["lucide-alarm-clock-check"] = "rbxassetid://70976944787280",
		["lucide-alarm-clock-minus"] = "rbxassetid://70856300954858",
		["lucide-alarm-clock-plus"] = "rbxassetid://96736786697131",
		["lucide-alarm-smoke"] = "rbxassetid://76581519928624",
		["lucide-ambulance"] = "rbxassetid://103392162911629",
		["lucide-ampersand"] = "rbxassetid://76900943277226",
		["lucide-ampersands"] = "rbxassetid://86469233094518",
		["lucide-antenna"] = "rbxassetid://112766612909532",
		["lucide-anvil"] = "rbxassetid://86432599455606",
		["lucide-app-window"] = "rbxassetid://87635787215081",
		["lucide-app-window-mac"] = "rbxassetid://108549782746996",
		["lucide-archive-x"] = "rbxassetid://134784309661522",
		["lucide-area-chart"] = "rbxassetid://107486186614989",
		["lucide-arrow-big-down-dash"] = "rbxassetid://125189777214718",
		["lucide-arrow-big-left-dash"] = "rbxassetid://132879301629314",
		["lucide-arrow-big-right-dash"] = "rbxassetid://121488142481379",
		["lucide-arrow-big-up-dash"] = "rbxassetid://106976910180035",
		["lucide-arrow-down-0-1"] = "rbxassetid://140381370510884",
		["lucide-arrow-down-1-0"] = "rbxassetid://130494621181478",
		["lucide-arrow-down-a-z"] = "rbxassetid://103554859233661",
		["lucide-arrow-down-from-line"] = "rbxassetid://81443516391691",
		["lucide-arrow-down-left-from-circle"] = "rbxassetid://73012719459961",
		["lucide-arrow-down-left-square"] = "rbxassetid://90976696713068",
		["lucide-arrow-down-narrow-wide"] = "rbxassetid://71046418862578",
		["lucide-arrow-down-right-from-circle"] = "rbxassetid://97668995487103",
		["lucide-arrow-down-right-square"] = "rbxassetid://128499661363473",
		["lucide-arrow-down-square"] = "rbxassetid://138838216140198",
		["lucide-arrow-down-to-dot"] = "rbxassetid://88868273845458",
		["lucide-arrow-down-to-line"] = "rbxassetid://137644743820952",
		["lucide-arrow-down-up"] = "rbxassetid://117405374619280",
		["lucide-arrow-down-wide-narrow"] = "rbxassetid://75826372885867",
		["lucide-arrow-down-z-a"] = "rbxassetid://118359795316087",
		["lucide-arrow-left-from-line"] = "rbxassetid://77381869318221",
		["lucide-arrow-left-square"] = "rbxassetid://135104418905606",
		["lucide-arrow-left-to-line"] = "rbxassetid://130252021035812",
		["lucide-arrow-right-from-line"] = "rbxassetid://107378199607331",
		["lucide-arrow-right-left"] = "rbxassetid://111890422557630",
		["lucide-arrow-right-square"] = "rbxassetid://115337431423227",
		["lucide-arrow-right-to-line"] = "rbxassetid://103829994761864",
		["lucide-arrow-up-0-1"] = "rbxassetid://139178256421912",
		["lucide-arrow-up-1-0"] = "rbxassetid://97298977768167",
		["lucide-arrow-up-a-z"] = "rbxassetid://97443044644659",
		["lucide-arrow-up-from-dot"] = "rbxassetid://103317134268223",
		["lucide-arrow-up-from-line"] = "rbxassetid://101711387260955",
		["lucide-arrow-up-left-from-circle"] = "rbxassetid://96382098119619",
		["lucide-arrow-up-left-square"] = "rbxassetid://101543880954604",
		["lucide-arrow-up-narrow-wide"] = "rbxassetid://122289869517959",
		["lucide-arrow-up-right-from-circle"] = "rbxassetid://102906718956851",
		["lucide-arrow-up-right-square"] = "rbxassetid://113196521639031",
		["lucide-arrow-up-square"] = "rbxassetid://112280252781879",
		["lucide-arrow-up-to-line"] = "rbxassetid://135365442561417",
		["lucide-arrow-up-wide-narrow"] = "rbxassetid://79052928363256",
		["lucide-arrow-up-z-a"] = "rbxassetid://93443333447390",
		["lucide-arrows-up-from-line"] = "rbxassetid://140178313470659",
		["lucide-atom"] = "rbxassetid://119051552929078",
		["lucide-audio-lines"] = "rbxassetid://133487746892141",
		["lucide-audio-waveform"] = "rbxassetid://135412900878575",
		["lucide-badge"] = "rbxassetid://78791133479661",
		["lucide-badge-alert"] = "rbxassetid://92904571921902",
		["lucide-badge-cent"] = "rbxassetid://110902979965426",
		["lucide-badge-check"] = "rbxassetid://76305757263548",
		["lucide-badge-dollar-sign"] = "rbxassetid://123225256208806",
		["lucide-badge-euro"] = "rbxassetid://82107326159074",
		["lucide-badge-help"] = "rbxassetid://83944903318576",
		["lucide-badge-indian-rupee"] = "rbxassetid://105958255216505",
		["lucide-badge-info"] = "rbxassetid://109792483526167",
		["lucide-badge-japanese-yen"] = "rbxassetid://96156476341857",
		["lucide-badge-minus"] = "rbxassetid://79191240000290",
		["lucide-badge-percent"] = "rbxassetid://129993801535784",
		["lucide-badge-plus"] = "rbxassetid://73308743105191",
		["lucide-badge-pound-sterling"] = "rbxassetid://104904198937382",
		["lucide-badge-russian-ruble"] = "rbxassetid://91738909980749",
		["lucide-badge-swiss-franc"] = "rbxassetid://102826901242684",
		["lucide-badge-x"] = "rbxassetid://117187082865205",
		["lucide-ban"] = "rbxassetid://109685306480139",
		["lucide-bar-chart-big"] = "rbxassetid://119295298711810",
		["lucide-bar-chart-horizontal-big"] = "rbxassetid://139737497124066",
		["lucide-battery-warning"] = "rbxassetid://119084304752903",
		["lucide-bean"] = "rbxassetid://108654318985558",
		["lucide-bean-off"] = "rbxassetid://75755103997845",
		["lucide-beef"] = "rbxassetid://93001452038647",
		["lucide-beer-off"] = "rbxassetid://135309228180602",
		["lucide-bell-dot"] = "rbxassetid://100564215426004",
		["lucide-bell-electric"] = "rbxassetid://120584905231603",
		["lucide-between-horizontal-end"] = "rbxassetid://97454674221809",
		["lucide-between-horizontal-start"] = "rbxassetid://122308710081740",
		["lucide-between-vertical-end"] = "rbxassetid://73288142609772",
		["lucide-between-vertical-start"] = "rbxassetid://96319480553759",
		["lucide-biohazard"] = "rbxassetid://137351193301090",
		["lucide-bird"] = "rbxassetid://78301366757596",
		["lucide-blend"] = "rbxassetid://99774242136996",
		["lucide-blinds"] = "rbxassetid://97128563480198",
		["lucide-blocks"] = "rbxassetid://116361302503360",
		["lucide-bolt"] = "rbxassetid://134172358414310",
		["lucide-book-a"] = "rbxassetid://130683776374615",
		["lucide-book-audio"] = "rbxassetid://84765914852101",
		["lucide-book-check"] = "rbxassetid://116693733550590",
		["lucide-book-copy"] = "rbxassetid://103556293898971",
		["lucide-book-dashed"] = "rbxassetid://90144560974060",
		["lucide-book-down"] = "rbxassetid://102612840928328",
		["lucide-book-headphones"] = "rbxassetid://101847018803943",
		["lucide-book-heart"] = "rbxassetid://79225550955168",
		["lucide-book-image"] = "rbxassetid://97175021450327",
		["lucide-book-key"] = "rbxassetid://78825638323167",
		["lucide-book-lock"] = "rbxassetid://136914298397858",
		["lucide-book-marked"] = "rbxassetid://130311722822005",
		["lucide-book-minus"] = "rbxassetid://111140800790677",
		["lucide-book-open-check"] = "rbxassetid://100175521109916",
		["lucide-book-open-text"] = "rbxassetid://83251408532985",
		["lucide-book-plus"] = "rbxassetid://135397977794739",
		["lucide-book-text"] = "rbxassetid://96481772943887",
		["lucide-book-type"] = "rbxassetid://80135728169729",
		["lucide-book-up"] = "rbxassetid://92592832226795",
		["lucide-book-up-2"] = "rbxassetid://74123009075829",
		["lucide-book-user"] = "rbxassetid://80586093636888",
		["lucide-book-x"] = "rbxassetid://75485266769989",
		["lucide-bookmark-check"] = "rbxassetid://103743627936816",
		["lucide-bookmark-x"] = "rbxassetid://115354177404954",
		["lucide-boom-box"] = "rbxassetid://88874304172044",
		["lucide-bot-message-square"] = "rbxassetid://79709292282995",
		["lucide-braces"] = "rbxassetid://92263187057993",
		["lucide-brackets"] = "rbxassetid://87406077670628",
		["lucide-brain"] = "rbxassetid://116902501990569",
		["lucide-brain-circuit"] = "rbxassetid://130830898675113",
		["lucide-brain-cog"] = "rbxassetid://76347059769903",
		["lucide-brick-wall"] = "rbxassetid://94677898150825",
		["lucide-briefcase-business"] = "rbxassetid://83989706459460",
		["lucide-briefcase-medical"] = "rbxassetid://101696204417639",
		["lucide-bring-to-front"] = "rbxassetid://105016868447258",
		["lucide-bug-off"] = "rbxassetid://72963988065933",
		["lucide-bug-play"] = "rbxassetid://109066688101101",
		["lucide-bus-front"] = "rbxassetid://89834398235413",
		["lucide-cable"] = "rbxassetid://122718774070506",
		["lucide-cable-car"] = "rbxassetid://75378206085314",
		["lucide-cake-slice"] = "rbxassetid://99501344714989",
		["lucide-calendar-fold"] = "rbxassetid://120622111767156",
		["lucide-calendar-minus-2"] = "rbxassetid://114139960753026",
		["lucide-calendar-plus-2"] = "rbxassetid://95708816339251",
		["lucide-candlestick-chart"] = "rbxassetid://99842864833044",
		["lucide-candy"] = "rbxassetid://113164012451432",
		["lucide-candy-cane"] = "rbxassetid://125416183674924",
		["lucide-candy-off"] = "rbxassetid://122702931937344",
		["lucide-captions"] = "rbxassetid://105023593632540",
		["lucide-captions-off"] = "rbxassetid://75480095441780",
		["lucide-car-front"] = "rbxassetid://79993076477613",
		["lucide-car-taxi-front"] = "rbxassetid://75623233937291",
		["lucide-caravan"] = "rbxassetid://78521421981947",
		["lucide-case-lower"] = "rbxassetid://95359311197985",
		["lucide-case-sensitive"] = "rbxassetid://133603526051277",
		["lucide-case-upper"] = "rbxassetid://77340278207531",
		["lucide-cassette-tape"] = "rbxassetid://113140472253110",
		["lucide-castle"] = "rbxassetid://104598700669384",
		["lucide-cat"] = "rbxassetid://118339348494810",
		["lucide-cctv"] = "rbxassetid://84978679477516",
		["lucide-check-check"] = "rbxassetid://101885204738917",
		["lucide-check-square-2"] = "rbxassetid://84113739446686",
		["lucide-chevron-down-circle"] = "rbxassetid://130642617728982",
		["lucide-chevron-down-square"] = "rbxassetid://84683053234548",
		["lucide-chevron-left-circle"] = "rbxassetid://70732746220332",
		["lucide-chevron-left-square"] = "rbxassetid://78492542000164",
		["lucide-chevron-right-circle"] = "rbxassetid://87038574131735",
		["lucide-chevron-right-square"] = "rbxassetid://119136642030742",
		["lucide-chevron-up-circle"] = "rbxassetid://111681831848531",
		["lucide-circle-arrow-down"] = "rbxassetid://129076838165145",
		["lucide-circle-arrow-left"] = "rbxassetid://88796613571531",
		["lucide-circle-arrow-out-down-left"] = "rbxassetid://107231337431973",
		["lucide-circle-arrow-out-down-right"] = "rbxassetid://70490689174861",
		["lucide-circle-arrow-out-up-left"] = "rbxassetid://79479678307645",
		["lucide-circle-arrow-out-up-right"] = "rbxassetid://127093834620465",
		["lucide-circle-arrow-right"] = "rbxassetid://97664127355280",
		["lucide-circle-arrow-up"] = "rbxassetid://72634350793509",
		["lucide-circle-check"] = "rbxassetid://88244323237265",
		["lucide-circle-check-big"] = "rbxassetid://105847305799404",
		["lucide-circle-chevron-down"] = "rbxassetid://88531529614731",
		["lucide-circle-chevron-left"] = "rbxassetid://109806050128867",
		["lucide-circle-chevron-right"] = "rbxassetid://130159833971034",
		["lucide-circle-chevron-up"] = "rbxassetid://126990996679640",
		["lucide-circle-dashed"] = "rbxassetid://122032109800866",
		["lucide-circle-divide"] = "rbxassetid://136980096833105",
		["lucide-circle-dollar-sign"] = "rbxassetid://102720278203768",
		["lucide-circle-dot-dashed"] = "rbxassetid://107222591318022",
		["lucide-circle-equal"] = "rbxassetid://83415595687523",
		["lucide-circle-fading-plus"] = "rbxassetid://97734885169321",
		["lucide-circle-gauge"] = "rbxassetid://79712667314679",
		["lucide-circle-help"] = "rbxassetid://132353516577418",
		["lucide-circle-minus"] = "rbxassetid://98163850412523",
		["lucide-circle-off"] = "rbxassetid://95467094528299",
		["lucide-circle-parking"] = "rbxassetid://117482323268433",
		["lucide-circle-parking-off"] = "rbxassetid://80459013698184",
		["lucide-circle-pause"] = "rbxassetid://88794740338426",
		["lucide-circle-percent"] = "rbxassetid://125429815212970",
		["lucide-circle-play"] = "rbxassetid://84481789029543",
		["lucide-circle-plus"] = "rbxassetid://117262167984222",
		["lucide-circle-power"] = "rbxassetid://127349877206105",
		["lucide-circle-slash"] = "rbxassetid://98431785453122",
		["lucide-circle-slash-2"] = "rbxassetid://79541029224240",
		["lucide-circle-stop"] = "rbxassetid://109423106908446",
		["lucide-circle-user"] = "rbxassetid://87167719100614",
		["lucide-circle-user-round"] = "rbxassetid://113831490904568",
		["lucide-circle-x"] = "rbxassetid://106305483906363",
		["lucide-circuit-board"] = "rbxassetid://124136951218642",
		["lucide-clipboard-minus"] = "rbxassetid://94779294031183",
		["lucide-clipboard-paste"] = "rbxassetid://79192963603923",
		["lucide-clipboard-pen"] = "rbxassetid://99195778697194",
		["lucide-clipboard-pen-line"] = "rbxassetid://103555830963651",
		["lucide-clipboard-plus"] = "rbxassetid://74352366953056",
		["lucide-cloud-download"] = "rbxassetid://78768373704516",
		["lucide-cloud-upload"] = "rbxassetid://86452290950086",
		["lucide-club"] = "rbxassetid://83110975306436",
		["lucide-code-xml"] = "rbxassetid://106124864132557",
		["lucide-columns-2"] = "rbxassetid://110924811097991",
		["lucide-columns-3"] = "rbxassetid://88214025452433",
		["lucide-columns-4"] = "rbxassetid://100379574150921",
		["lucide-combine"] = "rbxassetid://103133480717944",
		["lucide-computer"] = "rbxassetid://72888027377165",
		["lucide-cone"] = "rbxassetid://80255197365555",
		["lucide-construction"] = "rbxassetid://77845797691565",
		["lucide-contact-2"] = "rbxassetid://100454539997812",
		["lucide-contact-round"] = "rbxassetid://117599766367773",
		["lucide-container"] = "rbxassetid://135116917100753",
		["lucide-cooking-pot"] = "rbxassetid://100393801714299",
		["lucide-copy-check"] = "rbxassetid://92397569046734",
		["lucide-copy-minus"] = "rbxassetid://75815893695780",
		["lucide-copy-plus"] = "rbxassetid://138173295478363",
		["lucide-copy-slash"] = "rbxassetid://74395410823283",
		["lucide-copy-x"] = "rbxassetid://98741265066436",
		["lucide-creative-commons"] = "rbxassetid://111243376462256",
		["lucide-credit-card"] = "rbxassetid://124946887228472",
		["lucide-cuboid"] = "rbxassetid://117329818290748",
		["lucide-cylinder"] = "rbxassetid://99158693669056",
		["lucide-diamond-percent"] = "rbxassetid://138695404542126",
		["lucide-disc-2"] = "rbxassetid://135460247355994",
		["lucide-disc-3"] = "rbxassetid://118087373340436",
		["lucide-disc-album"] = "rbxassetid://101298984360789",
		["lucide-dna"] = "rbxassetid://131581201333424",
		["lucide-dna-off"] = "rbxassetid://90101733367858",
		["lucide-dock"] = "rbxassetid://96133720652582",
		["lucide-dog"] = "rbxassetid://123749328846346",
		["lucide-donut"] = "rbxassetid://123909563150383",
		["lucide-door-closed"] = "rbxassetid://118483980594708",
		["lucide-door-open"] = "rbxassetid://124230332524625",
		["lucide-dot"] = "rbxassetid://105006331197983",
		["lucide-drafting-compass"] = "rbxassetid://110585086142082",
		["lucide-drama"] = "rbxassetid://138828515077300",
		["lucide-dribbble"] = "rbxassetid://112906380564504",
		["lucide-drill"] = "rbxassetid://113833078477512",
		["lucide-drum"] = "rbxassetid://121019656655547",
		["lucide-dumbbell"] = "rbxassetid://130873531670678",
		["lucide-ear"] = "rbxassetid://92631431780796",
		["lucide-ear-off"] = "rbxassetid://81480882487332",
		["lucide-earth"] = "rbxassetid://75025349205767",
		["lucide-earth-lock"] = "rbxassetid://103673515494330",
		["lucide-eclipse"] = "rbxassetid://113566298471092",
		["lucide-egg-off"] = "rbxassetid://99146230558760",
		["lucide-ellipsis"] = "rbxassetid://95127553964880",
		["lucide-ellipsis-vertical"] = "rbxassetid://95771045694204",
		["lucide-facebook"] = "rbxassetid://98822363427090",
		["lucide-fence"] = "rbxassetid://90935998613863",
		["lucide-ferris-wheel"] = "rbxassetid://94538249337586",
		["lucide-file-code-2"] = "rbxassetid://77999709917415",
		["lucide-file-music"] = "rbxassetid://107180630571772",
		["lucide-file-pen"] = "rbxassetid://134577965177665",
		["lucide-file-pen-line"] = "rbxassetid://90852962587361",
		["lucide-file-sliders"] = "rbxassetid://133181135528313",
		["lucide-file-stack"] = "rbxassetid://132187715148899",
		["lucide-filter-x"] = "rbxassetid://85838104400923",
		["lucide-fire-extinguisher"] = "rbxassetid://84862159260845",
		["lucide-fish"] = "rbxassetid://114555142566431",
		["lucide-fish-off"] = "rbxassetid://99443044829026",
		["lucide-fish-symbol"] = "rbxassetid://123702927226939",
		["lucide-flame-kindling"] = "rbxassetid://136834319064926",
		["lucide-flask-conical-off"] = "rbxassetid://102385597737770",
		["lucide-fold-horizontal"] = "rbxassetid://133102230855922",
		["lucide-fold-vertical"] = "rbxassetid://128556601978376",
		["lucide-folder-dot"] = "rbxassetid://129773010201383",
		["lucide-folder-git"] = "rbxassetid://104507928948019",
		["lucide-folder-git-2"] = "rbxassetid://85014883332248",
		["lucide-folder-kanban"] = "rbxassetid://138103158509024",
		["lucide-folder-open-dot"] = "rbxassetid://90332268376865",
		["lucide-folder-pen"] = "rbxassetid://81838874164795",
		["lucide-folder-root"] = "rbxassetid://80403663819762",
		["lucide-folder-sync"] = "rbxassetid://137088423628527",
		["lucide-footprints"] = "rbxassetid://80792036653047",
		["lucide-forklift"] = "rbxassetid://117529645336183",
		["lucide-fullscreen"] = "rbxassetid://92176335589571",
		["lucide-gallery-horizontal"] = "rbxassetid://113964455804231",
		["lucide-gallery-horizontal-end"] = "rbxassetid://125589356860308",
		["lucide-gallery-thumbnails"] = "rbxassetid://123093292028306",
		["lucide-gallery-vertical"] = "rbxassetid://109130466006021",
		["lucide-gallery-vertical-end"] = "rbxassetid://122352399696695",
		["lucide-gantt-chart"] = "rbxassetid://122456724985241",
		["lucide-gantt-chart-square"] = "rbxassetid://73571197135748",
		["lucide-gauge-circle"] = "rbxassetid://110231832967256",
		["lucide-git-commit-horizontal"] = "rbxassetid://91306319670540",
		["lucide-git-commit-vertical"] = "rbxassetid://101185915909200",
		["lucide-git-compare-arrows"] = "rbxassetid://134203912676625",
		["lucide-git-graph"] = "rbxassetid://126789259203618",
		["lucide-git-pull-request-arrow"] = "rbxassetid://133155768650667",
		["lucide-git-pull-request-create"] = "rbxassetid://108540858735398",
		["lucide-git-pull-request-create-arrow"] = "rbxassetid://75317536980451",
		["lucide-github"] = "rbxassetid://140138081031269",
		["lucide-gitlab"] = "rbxassetid://109316577965403",
		["lucide-globe-lock"] = "rbxassetid://96469366281710",
		["lucide-goal"] = "rbxassetid://90015442702200",
		["lucide-grid-2x2"] = "rbxassetid://134599229810680",
		["lucide-grid-3x3"] = "rbxassetid://108197747587523",
		["lucide-grip"] = "rbxassetid://88188569450143",
		["lucide-group"] = "rbxassetid://79946652686375",
		["lucide-guitar"] = "rbxassetid://135654565391445",
		["lucide-ham"] = "rbxassetid://134057117057030",
		["lucide-hand-coins"] = "rbxassetid://85922324710029",
		["lucide-hand-heart"] = "rbxassetid://124155721578457",
		["lucide-hand-helping"] = "rbxassetid://95094264299544",
		["lucide-hand-platter"] = "rbxassetid://101356141176839",
		["lucide-handshake"] = "rbxassetid://121760224402586",
		["lucide-hard-drive-download"] = "rbxassetid://115854711953657",
		["lucide-hard-drive-upload"] = "rbxassetid://112990104477043",
		["lucide-hdmi-port"] = "rbxassetid://123935181216786",
		["lucide-heading"] = "rbxassetid://115666667306834",
		["lucide-heading-1"] = "rbxassetid://82056941503516",
		["lucide-heading-2"] = "rbxassetid://109194333144049",
		["lucide-heading-3"] = "rbxassetid://86456694536830",
		["lucide-heading-4"] = "rbxassetid://108808532352504",
		["lucide-heading-5"] = "rbxassetid://84468448396475",
		["lucide-heading-6"] = "rbxassetid://70885434512827",
		["lucide-headset"] = "rbxassetid://77155289443816",
		["lucide-heater"] = "rbxassetid://75867015789217",
		["lucide-helping-hand"] = "rbxassetid://82838882533396",
		["lucide-hop"] = "rbxassetid://87886892027508",
		["lucide-hop-off"] = "rbxassetid://124047203843704",
		["lucide-hospital"] = "rbxassetid://100542468114469",
		["lucide-hotel"] = "rbxassetid://88463240253197",
		["lucide-ice-cream-2"] = "rbxassetid://93935347717656",
		["lucide-ice-cream-bowl"] = "rbxassetid://116507918255217",
		["lucide-ice-cream-cone"] = "rbxassetid://72823870951577",
		["lucide-image-down"] = "rbxassetid://91697762317652",
		["lucide-image-up"] = "rbxassetid://95362531246536",
		["lucide-images"] = "rbxassetid://87539822715105",
		["lucide-indent-decrease"] = "rbxassetid://77902371540680",
		["lucide-indent-increase"] = "rbxassetid://116043459584133",
		["lucide-inspection-panel"] = "rbxassetid://93487140703578",
		["lucide-instagram"] = "rbxassetid://88504800931130",
		["lucide-iteration-ccw"] = "rbxassetid://114475186061127",
		["lucide-iteration-cw"] = "rbxassetid://130833288197698",
		["lucide-kanban"] = "rbxassetid://132557744047883",
		["lucide-kanban-square"] = "rbxassetid://124564901729634",
		["lucide-kanban-square-dashed"] = "rbxassetid://134205902924289",
		["lucide-key-round"] = "rbxassetid://116918931002434",
		["lucide-key-square"] = "rbxassetid://79693131186843",
		["lucide-keyboard-music"] = "rbxassetid://74763240290099",
		["lucide-land-plot"] = "rbxassetid://114974071140535",
		["lucide-laptop-minimal"] = "rbxassetid://91920768368168",
		["lucide-layers-2"] = "rbxassetid://87219208863328",
		["lucide-layers-3"] = "rbxassetid://114549653986465",
		["lucide-layout-panel-left"] = "rbxassetid://117264898598467",
		["lucide-layout-panel-top"] = "rbxassetid://135570881026156",
		["lucide-leafy-green"] = "rbxassetid://94770162749325",
		["lucide-library-big"] = "rbxassetid://135791941822287",
		["lucide-library-square"] = "rbxassetid://132158761398954",
		["lucide-ligature"] = "rbxassetid://75804099923602",
		["lucide-linkedin"] = "rbxassetid://102928864661994",
		["lucide-list-collapse"] = "rbxassetid://103651151660786",
		["lucide-list-filter"] = "rbxassetid://83186010624431",
		["lucide-list-restart"] = "rbxassetid://91193864293753",
		["lucide-list-todo"] = "rbxassetid://83287488939815",
		["lucide-list-tree"] = "rbxassetid://127759805921507",
		["lucide-loader-circle"] = "rbxassetid://71250150569964",
		["lucide-lock-keyhole"] = "rbxassetid://135504457058301",
		["lucide-lock-keyhole-open"] = "rbxassetid://132192657766903",
		["lucide-lock-open"] = "rbxassetid://71186154315213",
		["lucide-lollipop"] = "rbxassetid://102239398934579",
		["lucide-m-square"] = "rbxassetid://97856747717836",
		["lucide-mailbox"] = "rbxassetid://104064071799815",
		["lucide-map-pinned"] = "rbxassetid://78894827751778",
		["lucide-martini"] = "rbxassetid://108853683970464",
		["lucide-memory-stick"] = "rbxassetid://82464660673318",
		["lucide-menu-square"] = "rbxassetid://84168857053009",
		["lucide-merge"] = "rbxassetid://96640473379848",
		["lucide-message-circle-code"] = "rbxassetid://124462142601421",
		["lucide-message-circle-dashed"] = "rbxassetid://78559601215727",
		["lucide-message-circle-heart"] = "rbxassetid://122100978068245",
		["lucide-message-circle-more"] = "rbxassetid://72969556529414",
		["lucide-message-circle-off"] = "rbxassetid://106640802525475",
		["lucide-message-circle-plus"] = "rbxassetid://97202853233666",
		["lucide-message-circle-question"] = "rbxassetid://85003442346058",
		["lucide-message-circle-reply"] = "rbxassetid://96024981688039",
		["lucide-message-circle-warning"] = "rbxassetid://112239075926369",
		["lucide-message-circle-x"] = "rbxassetid://104081317224904",
		["lucide-message-square-code"] = "rbxassetid://139338315973052",
		["lucide-message-square-dashed"] = "rbxassetid://127422492651127",
		["lucide-message-square-diff"] = "rbxassetid://120745701209397",
		["lucide-message-square-dot"] = "rbxassetid://131246995114947",
		["lucide-message-square-heart"] = "rbxassetid://137436561363370",
		["lucide-message-square-more"] = "rbxassetid://76812000893936",
		["lucide-message-square-off"] = "rbxassetid://97376166485199",
		["lucide-message-square-plus"] = "rbxassetid://77957118386462",
		["lucide-message-square-quote"] = "rbxassetid://97203851012575",
		["lucide-message-square-reply"] = "rbxassetid://138540430807955",
		["lucide-message-square-share"] = "rbxassetid://94526690702300",
		["lucide-message-square-text"] = "rbxassetid://128095657789286",
		["lucide-message-square-warning"] = "rbxassetid://83694786088101",
		["lucide-message-square-x"] = "rbxassetid://83972010967159",
		["lucide-messages-square"] = "rbxassetid://112345482432498",
		["lucide-mic-vocal"] = "rbxassetid://116345765074785",
		["lucide-milk"] = "rbxassetid://119818923307142",
		["lucide-milk-off"] = "rbxassetid://72925919409773",
		["lucide-monitor-check"] = "rbxassetid://112341875921743",
		["lucide-monitor-dot"] = "rbxassetid://132673547251589",
		["lucide-monitor-down"] = "rbxassetid://132502390896673",
		["lucide-monitor-pause"] = "rbxassetid://99458637542686",
		["lucide-monitor-play"] = "rbxassetid://107640137618506",
		["lucide-monitor-smartphone"] = "rbxassetid://81757216234228",
		["lucide-monitor-stop"] = "rbxassetid://99235976282671",
		["lucide-monitor-up"] = "rbxassetid://116018518624879",
		["lucide-monitor-x"] = "rbxassetid://102604336229610",
		["lucide-moon-star"] = "rbxassetid://137086737657962",
		["lucide-mouse-pointer-square"] = "rbxassetid://112337311970951",
		["lucide-mouse-pointer-square-dashed"] = "rbxassetid://80677641664079",
		["lucide-move-down"] = "rbxassetid://85099736811132",
		["lucide-move-down-left"] = "rbxassetid://138054515129112",
		["lucide-move-down-right"] = "rbxassetid://116621809745618",
		["lucide-move-left"] = "rbxassetid://89444723083105",
		["lucide-move-right"] = "rbxassetid://133586722586273",
		["lucide-move-up"] = "rbxassetid://76410952730524",
		["lucide-move-up-left"] = "rbxassetid://102293680652367",
		["lucide-move-up-right"] = "rbxassetid://88087592569369",
		["lucide-nfc"] = "rbxassetid://119131457808272",
		["lucide-notebook"] = "rbxassetid://93996170225525",
		["lucide-notebook-pen"] = "rbxassetid://70494109504383",
		["lucide-notebook-tabs"] = "rbxassetid://113749031276097",
		["lucide-notebook-text"] = "rbxassetid://86811328922423",
		["lucide-notepad-text"] = "rbxassetid://104957079697866",
		["lucide-notepad-text-dashed"] = "rbxassetid://113624610966525",
		["lucide-nut"] = "rbxassetid://77621843968987",
		["lucide-nut-off"] = "rbxassetid://84877157781266",
		["lucide-octagon-alert"] = "rbxassetid://101226496664732",
		["lucide-octagon-pause"] = "rbxassetid://127095623629829",
		["lucide-octagon-x"] = "rbxassetid://103912968479362",
		["lucide-orbit"] = "rbxassetid://79200159961573",
		["lucide-paint-roller"] = "rbxassetid://76545833297923",
		["lucide-panel-bottom"] = "rbxassetid://86537618399617",
		["lucide-panel-bottom-close"] = "rbxassetid://91281796987492",
		["lucide-panel-bottom-dashed"] = "rbxassetid://130167117027190",
		["lucide-panel-bottom-inactive"] = "rbxassetid://97483023786802",
		["lucide-panel-bottom-open"] = "rbxassetid://86549932703136",
		["lucide-panel-left"] = "rbxassetid://125599129725759",
		["lucide-panel-left-close"] = "rbxassetid://106532774300164",
		["lucide-panel-left-dashed"] = "rbxassetid://115976249358122",
		["lucide-panel-left-inactive"] = "rbxassetid://102689057283340",
		["lucide-panel-left-open"] = "rbxassetid://126704485649345",
		["lucide-panel-right"] = "rbxassetid://83386566029978",
		["lucide-panel-right-close"] = "rbxassetid://133236216519470",
		["lucide-panel-right-dashed"] = "rbxassetid://138321632890167",
		["lucide-panel-right-inactive"] = "rbxassetid://95197732140314",
		["lucide-panel-right-open"] = "rbxassetid://107436518875633",
		["lucide-panel-top"] = "rbxassetid://80001561556081",
		["lucide-panel-top-close"] = "rbxassetid://124467779594157",
		["lucide-panel-top-dashed"] = "rbxassetid://79452019243803",
		["lucide-panel-top-inactive"] = "rbxassetid://135806161551683",
		["lucide-panel-top-open"] = "rbxassetid://88468571469051",
		["lucide-panels-left-bottom"] = "rbxassetid://100709335124708",
		["lucide-panels-right-bottom"] = "rbxassetid://118563843738058",
		["lucide-panels-top-left"] = "rbxassetid://119230493302275",
		["lucide-parentheses"] = "rbxassetid://117743859847736",
		["lucide-parking-circle"] = "rbxassetid://132958171449207",
		["lucide-parking-circle-off"] = "rbxassetid://90293787674695",
		["lucide-parking-meter"] = "rbxassetid://95540023655686",
		["lucide-parking-square"] = "rbxassetid://119709845027214",
		["lucide-parking-square-off"] = "rbxassetid://111516007201199",
		["lucide-paw-print"] = "rbxassetid://97578437331341",
		["lucide-pc-case"] = "rbxassetid://134071343822649",
		["lucide-pen"] = "rbxassetid://101486948449510",
		["lucide-pen-line"] = "rbxassetid://108991407462745",
		["lucide-pen-square"] = "rbxassetid://124290018373176",
		["lucide-pencil-line"] = "rbxassetid://97622550721067",
		["lucide-pencil-ruler"] = "rbxassetid://83914055949508",
		["lucide-pentagon"] = "rbxassetid://133006808893408",
		["lucide-percent-circle"] = "rbxassetid://120133426400204",
		["lucide-percent-diamond"] = "rbxassetid://116484660741674",
		["lucide-percent-square"] = "rbxassetid://123104718284792",
		["lucide-pi"] = "rbxassetid://94324814221349",
		["lucide-pi-square"] = "rbxassetid://104995627137456",
		["lucide-piano"] = "rbxassetid://119387553084830",
		["lucide-pickaxe"] = "rbxassetid://111300940329486",
		["lucide-picture-in-picture"] = "rbxassetid://131356651374909",
		["lucide-picture-in-picture-2"] = "rbxassetid://82685697007608",
		["lucide-pilcrow"] = "rbxassetid://73426591830540",
		["lucide-pilcrow-square"] = "rbxassetid://104294263901485",
		["lucide-pill"] = "rbxassetid://102063979166015",
		["lucide-plane-landing"] = "rbxassetid://127564654216931",
		["lucide-plane-takeoff"] = "rbxassetid://71424495151201",
		["lucide-play-square"] = "rbxassetid://88949301532557",
		["lucide-plug"] = "rbxassetid://92495517782055",
		["lucide-plug-2"] = "rbxassetid://90278231790155",
		["lucide-plug-zap"] = "rbxassetid://120081085677067",
		["lucide-plug-zap-2"] = "rbxassetid://114634662672913",
		["lucide-pocket"] = "rbxassetid://84604104357709",
		["lucide-pocket-knife"] = "rbxassetid://75327579226876",
		["lucide-pointer-off"] = "rbxassetid://121208450103912",
		["lucide-popcorn"] = "rbxassetid://131831744800890",
		["lucide-popsicle"] = "rbxassetid://104185203372496",
		["lucide-power-circle"] = "rbxassetid://116376776686511",
		["lucide-power-square"] = "rbxassetid://119684962977179",
		["lucide-presentation"] = "rbxassetid://116401163910084",
		["lucide-projector"] = "rbxassetid://73231680903652",
		["lucide-proportions"] = "rbxassetid://78144579158638",
		["lucide-pyramid"] = "rbxassetid://132485249599747",
		["lucide-qr-code"] = "rbxassetid://113440393569209",
		["lucide-rabbit"] = "rbxassetid://114280087699339",
		["lucide-radar"] = "rbxassetid://132868138496209",
		["lucide-radiation"] = "rbxassetid://100877813176471",
		["lucide-radical"] = "rbxassetid://108409175619446",
		["lucide-radio-tower"] = "rbxassetid://88833838205757",
		["lucide-radius"] = "rbxassetid://74995747675698",
		["lucide-rail-symbol"] = "rbxassetid://97316226200213",
		["lucide-rainbow"] = "rbxassetid://103765621191575",
		["lucide-rat"] = "rbxassetid://87357329634876",
		["lucide-ratio"] = "rbxassetid://93282099315884",
		["lucide-receipt"] = "rbxassetid://92008292109070",
		["lucide-receipt-cent"] = "rbxassetid://112492211580771",
		["lucide-receipt-euro"] = "rbxassetid://133191175020669",
		["lucide-receipt-indian-rupee"] = "rbxassetid://133266746153788",
		["lucide-receipt-japanese-yen"] = "rbxassetid://124042872765776",
		["lucide-receipt-pound-sterling"] = "rbxassetid://100101322122623",
		["lucide-receipt-russian-ruble"] = "rbxassetid://121506664677675",
		["lucide-receipt-swiss-franc"] = "rbxassetid://99002246681862",
		["lucide-receipt-text"] = "rbxassetid://100006409297382",
		["lucide-rectangle-ellipsis"] = "rbxassetid://107119201863591",
		["lucide-redo-dot"] = "rbxassetid://103006780441917",
		["lucide-refresh-ccw-dot"] = "rbxassetid://82338761134697",
		["lucide-refresh-cw-off"] = "rbxassetid://70915551154203",
		["lucide-remove-formatting"] = "rbxassetid://138608399804923",
		["lucide-repeat-2"] = "rbxassetid://103267027937654",
		["lucide-replace"] = "rbxassetid://107047557421203",
		["lucide-replace-all"] = "rbxassetid://100838712445846",
		["lucide-ribbon"] = "rbxassetid://138074895056157",
		["lucide-roller-coaster"] = "rbxassetid://97027135474963",
		["lucide-rotate-ccw-square"] = "rbxassetid://109860100695153",
		["lucide-rotate-cw-square"] = "rbxassetid://125618900116298",
		["lucide-route"] = "rbxassetid://92054788599928",
		["lucide-route-off"] = "rbxassetid://84281383994516",
		["lucide-router"] = "rbxassetid://137822323057124",
		["lucide-rows"] = "rbxassetid://137919453076186",
		["lucide-rows-2"] = "rbxassetid://95783038014917",
		["lucide-rows-3"] = "rbxassetid://120887473789104",
		["lucide-rows-4"] = "rbxassetid://116714271746099",
		["lucide-salad"] = "rbxassetid://126822773594847",
		["lucide-sandwich"] = "rbxassetid://125331738014611",
		["lucide-satellite"] = "rbxassetid://76405829153460",
		["lucide-satellite-dish"] = "rbxassetid://80919601328215",
		["lucide-save-all"] = "rbxassetid://130108174247404",
		["lucide-scan-barcode"] = "rbxassetid://97414347978098",
		["lucide-scan-eye"] = "rbxassetid://109514269737059",
		["lucide-scan-search"] = "rbxassetid://133304136560518",
		["lucide-scan-text"] = "rbxassetid://135056446730766",
		["lucide-scatter-chart"] = "rbxassetid://74267179296978",
		["lucide-school"] = "rbxassetid://127958337382355",
		["lucide-school-2"] = "rbxassetid://85807427737192",
		["lucide-scissors-line-dashed"] = "rbxassetid://136613376152055",
		["lucide-scissors-square"] = "rbxassetid://74695197837525",
		["lucide-scissors-square-dashed-bottom"] = "rbxassetid://107920465612561",
		["lucide-scroll-text"] = "rbxassetid://93551675076113",
		["lucide-search-check"] = "rbxassetid://135876289053244",
		["lucide-search-code"] = "rbxassetid://96217854889522",
		["lucide-search-slash"] = "rbxassetid://103651057689299",
		["lucide-search-x"] = "rbxassetid://107116182495739",
		["lucide-send-horizontal"] = "rbxassetid://71350661970492",
		["lucide-send-to-back"] = "rbxassetid://128357510439179",
		["lucide-shapes"] = "rbxassetid://72318824907864",
		["lucide-shell"] = "rbxassetid://103995324275618",
		["lucide-shield-ban"] = "rbxassetid://124352578023288",
		["lucide-shield-ellipsis"] = "rbxassetid://93065391097116",
		["lucide-shield-half"] = "rbxassetid://123735656472960",
		["lucide-shield-minus"] = "rbxassetid://80388855203128",
		["lucide-shield-plus"] = "rbxassetid://121205118266112",
		["lucide-shield-question"] = "rbxassetid://114815120818758",
		["lucide-shield-x"] = "rbxassetid://75826463279777",
		["lucide-ship"] = "rbxassetid://98574156558498",
		["lucide-ship-wheel"] = "rbxassetid://130141263234416",
		["lucide-shopping-basket"] = "rbxassetid://110161824939086",
		["lucide-sigma-square"] = "rbxassetid://132360260153111",
		["lucide-signpost"] = "rbxassetid://97962937781200",
		["lucide-signpost-big"] = "rbxassetid://87216549939239",
		["lucide-sliders-vertical"] = "rbxassetid://75780544616650",
		["lucide-smartphone-nfc"] = "rbxassetid://121578015636822",
		["lucide-snail"] = "rbxassetid://104438747965017",
		["lucide-soup"] = "rbxassetid://123867447658880",
		["lucide-space"] = "rbxassetid://86056382889566",
		["lucide-spade"] = "rbxassetid://121221766194945",
		["lucide-sparkle"] = "rbxassetid://83114431765537",
		["lucide-sparkles"] = "rbxassetid://105634041692696",
		["lucide-speech"] = "rbxassetid://86788645272110",
		["lucide-spell-check"] = "rbxassetid://139048235918692",
		["lucide-spell-check-2"] = "rbxassetid://77691901804556",
		["lucide-spline"] = "rbxassetid://127621289965723",
		["lucide-split"] = "rbxassetid://124184087776521",
		["lucide-split-square-horizontal"] = "rbxassetid://71187946462875",
		["lucide-split-square-vertical"] = "rbxassetid://77254227779817",
		["lucide-spray-can"] = "rbxassetid://97652569554326",
		["lucide-square-activity"] = "rbxassetid://123457120309378",
		["lucide-square-arrow-down"] = "rbxassetid://116832660638208",
		["lucide-square-arrow-down-left"] = "rbxassetid://90743878595626",
		["lucide-square-arrow-down-right"] = "rbxassetid://111115470362134",
		["lucide-square-arrow-left"] = "rbxassetid://118414350090559",
		["lucide-square-arrow-out-down-left"] = "rbxassetid://118423572451505",
		["lucide-square-arrow-out-down-right"] = "rbxassetid://82860326458804",
		["lucide-square-arrow-out-up-left"] = "rbxassetid://107517171610982",
		["lucide-square-arrow-out-up-right"] = "rbxassetid://96480170164917",
		["lucide-square-arrow-right"] = "rbxassetid://137471464720012",
		["lucide-square-arrow-up"] = "rbxassetid://130005030476582",
		["lucide-square-arrow-up-left"] = "rbxassetid://103366812234876",
		["lucide-square-arrow-up-right"] = "rbxassetid://80186154045078",
		["lucide-square-asterisk"] = "rbxassetid://85576779554554",
		["lucide-square-bottom-dashed-scissors"] = "rbxassetid://105977668655594",
		["lucide-square-check"] = "rbxassetid://122631573561562",
		["lucide-square-check-big"] = "rbxassetid://139404784607168",
		["lucide-square-chevron-down"] = "rbxassetid://120680078209607",
		["lucide-square-chevron-left"] = "rbxassetid://75397936728579",
		["lucide-square-chevron-right"] = "rbxassetid://76189118488226",
		["lucide-square-chevron-up"] = "rbxassetid://97181506287521",
		["lucide-square-code"] = "rbxassetid://76845656194464",
		["lucide-square-dashed-bottom"] = "rbxassetid://133040895929365",
		["lucide-square-dashed-bottom-code"] = "rbxassetid://103061363625640",
		["lucide-square-dashed-kanban"] = "rbxassetid://114545633956348",
		["lucide-square-dashed-mouse-pointer"] = "rbxassetid://123670726680392",
		["lucide-square-divide"] = "rbxassetid://107353979642451",
		["lucide-square-dot"] = "rbxassetid://110899495515389",
		["lucide-square-equal"] = "rbxassetid://124042600382551",
		["lucide-square-function"] = "rbxassetid://83985860709793",
		["lucide-square-gantt-chart"] = "rbxassetid://107284369076219",
		["lucide-square-kanban"] = "rbxassetid://97476877950543",
		["lucide-square-library"] = "rbxassetid://81887890003221",
		["lucide-square-m"] = "rbxassetid://135912337332436",
		["lucide-square-menu"] = "rbxassetid://135438142591878",
		["lucide-square-minus"] = "rbxassetid://78721357781624",
		["lucide-square-mouse-pointer"] = "rbxassetid://127552100194692",
		["lucide-square-parking"] = "rbxassetid://91463654971693",
		["lucide-square-parking-off"] = "rbxassetid://111927816549509",
		["lucide-square-pen"] = "rbxassetid://71257379947442",
		["lucide-square-percent"] = "rbxassetid://113289006657504",
		["lucide-square-pi"] = "rbxassetid://132511605174622",
		["lucide-square-pilcrow"] = "rbxassetid://87094629814766",
		["lucide-square-play"] = "rbxassetid://138697695062525",
		["lucide-square-plus"] = "rbxassetid://91942389112860",
		["lucide-square-power"] = "rbxassetid://120703265040347",
		["lucide-square-radical"] = "rbxassetid://134223878880054",
		["lucide-square-scissors"] = "rbxassetid://78779074277571",
		["lucide-square-sigma"] = "rbxassetid://94523643558062",
		["lucide-square-slash"] = "rbxassetid://78987954134223",
		["lucide-square-split-horizontal"] = "rbxassetid://125857047694996",
		["lucide-square-split-vertical"] = "rbxassetid://126418050285776",
		["lucide-square-stack"] = "rbxassetid://94687061933604",
		["lucide-square-terminal"] = "rbxassetid://75828907654568",
		["lucide-square-user"] = "rbxassetid://140235161621168",
		["lucide-square-user-round"] = "rbxassetid://81288587564855",
		["lucide-square-x"] = "rbxassetid://76206131996728",
		["lucide-squircle"] = "rbxassetid://99439828273252",
		["lucide-squirrel"] = "rbxassetid://120668151944533",
		["lucide-stamp"] = "rbxassetid://85130810524517",
		["lucide-step-back"] = "rbxassetid://120706787286328",
		["lucide-step-forward"] = "rbxassetid://91046009066136",
		["lucide-store"] = "rbxassetid://121962391563311",
		["lucide-subtitles"] = "rbxassetid://134234590631375",
		["lucide-swatch-book"] = "rbxassetid://70990631477660",
		["lucide-table-cells-merge"] = "rbxassetid://118490713113220",
		["lucide-table-cells-split"] = "rbxassetid://113945031629733",
		["lucide-table-columns-split"] = "rbxassetid://79195518284331",
		["lucide-table-properties"] = "rbxassetid://135976623395143",
		["lucide-table-rows-split"] = "rbxassetid://126696533672175",
		["lucide-tablet-smartphone"] = "rbxassetid://78186066591210",
		["lucide-tablets"] = "rbxassetid://88043022962639",
		["lucide-tally-1"] = "rbxassetid://90000711698807",
		["lucide-tally-2"] = "rbxassetid://99935651880614",
		["lucide-tally-3"] = "rbxassetid://98958831676946",
		["lucide-tally-4"] = "rbxassetid://128656473677471",
		["lucide-tally-5"] = "rbxassetid://101955254503648",
		["lucide-tangent"] = "rbxassetid://103123484115035",
		["lucide-telescope"] = "rbxassetid://103588488639070",
		["lucide-tent-tree"] = "rbxassetid://85050403463582",
		["lucide-test-tube"] = "rbxassetid://139701481278358",
		["lucide-test-tube-2"] = "rbxassetid://118913572969135",
		["lucide-test-tube-diagonal"] = "rbxassetid://121621592892259",
		["lucide-test-tubes"] = "rbxassetid://117323642962952",
		["lucide-text"] = "rbxassetid://99369759989955",
		["lucide-text-quote"] = "rbxassetid://102573021965795",
		["lucide-text-search"] = "rbxassetid://114489224126711",
		["lucide-text-select"] = "rbxassetid://99310852917353",
		["lucide-theater"] = "rbxassetid://89919220874053",
		["lucide-ticket-check"] = "rbxassetid://117888043623314",
		["lucide-ticket-minus"] = "rbxassetid://89176175166723",
		["lucide-ticket-percent"] = "rbxassetid://88410626824232",
		["lucide-ticket-plus"] = "rbxassetid://83968600419805",
		["lucide-ticket-slash"] = "rbxassetid://79392492298521",
		["lucide-ticket-x"] = "rbxassetid://86658718829072",
		["lucide-torus"] = "rbxassetid://78822043673501",
		["lucide-touchpad"] = "rbxassetid://112333029100357",
		["lucide-touchpad-off"] = "rbxassetid://86546394503986",
		["lucide-tower-control"] = "rbxassetid://128131047012652",
		["lucide-tractor"] = "rbxassetid://87948191954230",
		["lucide-traffic-cone"] = "rbxassetid://87190332091101",
		["lucide-train-front"] = "rbxassetid://91480038985820",
		["lucide-train-front-tunnel"] = "rbxassetid://77194453402235",
		["lucide-train-track"] = "rbxassetid://105798879242186",
		["lucide-tram-front"] = "rbxassetid://80023103356955",
		["lucide-tree-palm"] = "rbxassetid://111070569131758",
		["lucide-trello"] = "rbxassetid://90438659765426",
		["lucide-triangle-alert"] = "rbxassetid://91165848022002",
		["lucide-triangle-right"] = "rbxassetid://105796120965583",
		["lucide-turtle"] = "rbxassetid://73899487161474",
		["lucide-twitch"] = "rbxassetid://90697389361633",
		["lucide-twitter"] = "rbxassetid://90424880717042",
		["lucide-umbrella-off"] = "rbxassetid://111820268638089",
		["lucide-undo-dot"] = "rbxassetid://102793353935041",
		["lucide-unfold-horizontal"] = "rbxassetid://85781955020909",
		["lucide-unfold-vertical"] = "rbxassetid://122887666597646",
		["lucide-ungroup"] = "rbxassetid://76318446818069",
		["lucide-university"] = "rbxassetid://102146636224428",
		["lucide-unlock-keyhole"] = "rbxassetid://126931549237422",
		["lucide-unplug"] = "rbxassetid://123150141199349",
		["lucide-user-2"] = "rbxassetid://92481398073007",
		["lucide-user-check-2"] = "rbxassetid://73224920504446",
		["lucide-user-circle"] = "rbxassetid://111917761312899",
		["lucide-user-circle-2"] = "rbxassetid://96888447186214",
		["lucide-user-cog-2"] = "rbxassetid://115462370853742",
		["lucide-user-minus-2"] = "rbxassetid://93808234717021",
		["lucide-user-plus-2"] = "rbxassetid://104764183758140",
		["lucide-user-round-check"] = "rbxassetid://99288072031664",
		["lucide-user-round-cog"] = "rbxassetid://127120627937146",
		["lucide-user-round-minus"] = "rbxassetid://129866427748569",
		["lucide-user-round-plus"] = "rbxassetid://101991526004413",
		["lucide-user-round-search"] = "rbxassetid://114857943818454",
		["lucide-user-round-x"] = "rbxassetid://89227016198055",
		["lucide-user-search"] = "rbxassetid://110388873642450",
		["lucide-user-square"] = "rbxassetid://136305896243658",
		["lucide-user-square-2"] = "rbxassetid://71391894371551",
		["lucide-user-x-2"] = "rbxassetid://96976557144947",
		["lucide-users-2"] = "rbxassetid://138651149526372",
		["lucide-users-round"] = "rbxassetid://103880524805720",
		["lucide-utility-pole"] = "rbxassetid://137834357386674",
		["lucide-variable"] = "rbxassetid://73932604072578",
		["lucide-vault"] = "rbxassetid://107415856993701",
		["lucide-vegan"] = "rbxassetid://127691293819852",
		["lucide-videotape"] = "rbxassetid://92799250697204",
		["lucide-vote"] = "rbxassetid://137637654521705",
		["lucide-wallet-2"] = "rbxassetid://120839431200970",
		["lucide-wallet-cards"] = "rbxassetid://86866924072285",
		["lucide-wallet-minimal"] = "rbxassetid://77655892701714",
		["lucide-wallpaper"] = "rbxassetid://76631821212930",
		["lucide-wand-sparkles"] = "rbxassetid://115623066336607",
		["lucide-warehouse"] = "rbxassetid://126757874656976",
		["lucide-washing-machine"] = "rbxassetid://72331434583186",
		["lucide-waypoints"] = "rbxassetid://101997233404191",
		["lucide-webhook"] = "rbxassetid://110638252405523",
		["lucide-webhook-off"] = "rbxassetid://71995352392407",
		["lucide-weight"] = "rbxassetid://79312026690586",
		["lucide-wheat"] = "rbxassetid://115823998996262",
		["lucide-wheat-off"] = "rbxassetid://110571881208127",
		["lucide-whole-word"] = "rbxassetid://110504483563993",
		["lucide-wine"] = "rbxassetid://101623153529226",
		["lucide-wine-off"] = "rbxassetid://131814228138093",
		["lucide-workflow"] = "rbxassetid://78971198932745",
		["lucide-worm"] = "rbxassetid://98855303743824",
		["lucide-youtube"] = "rbxassetid://134880265650906",
		["lucide-zap"] = "rbxassetid://109718589733073",
		["lucide-zap-off"] = "rbxassetid://115642996489807",
}

-- Public image IDs only. The runtime never fetches an icon catalog.
local IconAliases = {
  ["add"] = "plus",
  ["animal"] = "paw-print",
  ["animals"] = "paw-print",
  ["close"] = "x",
  ["config"] = "settings",
  ["configuration"] = "settings",
  ["controller"] = "gamepad-2",
  ["dark-mode"] = "moon",
  ["error"] = "circle-x",
  ["favorite"] = "star",
  ["favorites"] = "star",
  ["favourite"] = "star",
  ["favourites"] = "star",
  ["find"] = "search",
  ["game-controller"] = "gamepad-2",
  ["gamepad2"] = "gamepad-2",
  ["gear"] = "settings",
  ["help"] = "help-circle",
  ["house"] = "home",
  ["inventory"] = "backpack",
  ["light-mode"] = "sun",
  ["magnifier"] = "search",
  ["notification"] = "bell",
  ["notifications"] = "bell",
  ["ok"] = "check",
  ["paw"] = "paw-print",
  ["paws"] = "paw-print",
  ["people"] = "users",
  ["pet"] = "paw-print",
  ["pets"] = "paw-print",
  ["preferences"] = "settings",
  ["profile"] = "user",
  ["reload"] = "refresh-cw",
  ["stats"] = "bar-chart",
  ["success"] = "circle-check",
  ["sync"] = "refresh-cw",
  ["theme"] = "palette",
  ["tools"] = "wrench",
  ["user-round"] = "user",
  ["warning"] = "triangle-alert",
  ["world"] = "globe",
}

local function iconKey(value)
  if type(value) ~= "string" then return nil end
  local key = value:match("^%s*(.-)%s*$")
  key = key:gsub("(%l)(%u)", "%1-%2"):lower():gsub("[%s_]+", "-"):gsub("^lucide%-", "")
  if key == "" or key:sub(1, 7) == "lucide-" or key:find("[^a-z0-9%-]") or key:find("%-%-")
      or key:sub(1, 1) == "-" or key:sub(-1) == "-" or key:match("^%d+$") then
    return nil
  end
  return key
end

local function imageAsset(value: unknown)
  if type(value) == "number" then
    if value <= 0 or value > 9007199254740991 or value % 1 ~= 0 then return nil end
    return "rbxassetid://" .. string.format("%.0f", value)
  end
  if type(value) ~= "string" then return nil end
  local digits = value:match("^rbxassetid://([1-9]%d*)$") or value:match("^([1-9]%d*)$")
  if digits and #digits <= 19 then return "rbxassetid://" .. digits end
  return nil
end

function Dyntic_Library:GetIcon(value)
  local image = imageAsset(value)
  if image then return image end
  if type(value) == "string" and (value:match("^https?://") or value:match("^rbxasset://")
      or value:match("^rbxthumb://") or value:match("^rbxgameasset://")) then
    return value
  end
  local key = iconKey(value)
  if key then return FluentIcons["lucide-" .. (IconAliases[key] or key)] end
  return nil
end

local function availableIconKey(name)
  local key = iconKey(name)
  if not key then return nil, "Use a valid icon name." end
  if IconAliases[key] or FluentIcons["lucide-" .. key] then
    return nil, "This icon name is already in use."
  end
  return key
end

function Dyntic_Library:RegisterIcon(name, assetId)
  local key, err = availableIconKey(name)
  if not key then return false, err end
  local image = imageAsset(assetId)
  if not image then return false, "Enter a positive Roblox image ID." end
  FluentIcons["lucide-" .. key] = image
  return true
end

function Dyntic_Library:RegisterIconAlias(name, target)
  local key, err = availableIconKey(name)
  if not key then return false, err end
  local targetKey = iconKey(target)
  if not targetKey then return false, "Choose an existing icon." end
  targetKey = IconAliases[targetKey] or targetKey
  if not FluentIcons["lucide-" .. targetKey] then return false, "Choose an existing icon." end
  IconAliases[key] = targetKey
  return true
end

function Dyntic_Library:ListIcons(includeAliases)
  local names = {}
  for key in pairs(FluentIcons) do table.insert(names, key:sub(8)) end
  if includeAliases then
    for key in pairs(IconAliases) do table.insert(names, key) end
  end
  table.sort(names)
  return names
end

local function GetIcon(value)
  if value == nil or value == "" then return "" end
  return Dyntic_Library:GetIcon(value) or FluentIcons["lucide-home"]
end

local Theme = {
  CanvasTop = Color3.fromRGB(10, 13, 20),
  CanvasBottom = Color3.fromRGB(7, 10, 16),
  HeaderBg = Color3.fromRGB(11, 15, 23),
  SidebarBg = Color3.fromRGB(8, 11, 17),
  Card = Color3.fromRGB(15, 19, 28),
  CardHover = Color3.fromRGB(20, 25, 37),
  CardPress = Color3.fromRGB(12, 16, 24),
  InputBg = Color3.fromRGB(9, 12, 19),
  SurfaceRaised = Color3.fromRGB(21, 27, 40),
  TabActiveBg = Color3.fromRGB(22, 31, 48),
  TabHoverBg = Color3.fromRGB(16, 22, 34),
  DropdownBg = Color3.fromRGB(11, 15, 23),
  ModalBg = Color3.fromRGB(12, 16, 25),
  Overlay = Color3.fromRGB(4, 6, 11),
  BorderSubtle = Color3.fromRGB(26, 33, 47),
  BorderCard = Color3.fromRGB(31, 39, 54),
  BorderHover = Color3.fromRGB(52, 65, 88),
  BorderInput = Color3.fromRGB(36, 45, 62),
  TextPrimary = Color3.fromRGB(230, 237, 248),
  TextBright = Color3.fromRGB(238, 244, 255),
  TextSecondary = Color3.fromRGB(146, 160, 184),
  TextMuted = Color3.fromRGB(120, 134, 158),
  TextTabIdle = Color3.fromRGB(138, 152, 176),
  TextTabHover = Color3.fromRGB(204, 216, 234),
  TextOption = Color3.fromRGB(166, 180, 204),
  Accent = Color3.fromRGB(79, 134, 236),
  AccentSoft = Color3.fromRGB(122, 168, 246),
  TrackOff = Color3.fromRGB(24, 31, 45),
  TrackStrokeOff = Color3.fromRGB(48, 60, 82),
  KnobOff = Color3.fromRGB(146, 160, 184),
  SliderTrack = Color3.fromRGB(28, 36, 52),
  SliderTrackStroke = Color3.fromRGB(42, 53, 74),
  DangerFill = Color3.fromRGB(156, 46, 52),
  DangerHover = Color3.fromRGB(184, 56, 62),
  DangerIcon = Color3.fromRGB(232, 110, 114),
}

do
  Custom.ColorRGB = Theme.Accent

  function Custom:Create(Name, Properties, Parent)
    local _instance = Instance.new(Name)

    if _instance:IsA("GuiBase2d") then
      _instance.AutoLocalize = false
    end

    for i, v in pairs(Properties) do
      _instance[i] = v
    end

    if Parent then
      _instance.Parent = Parent
    end

    return _instance
  end

  function Custom:ApplyCardStyle(frame, radius)
    frame.BackgroundColor3 = Theme.Card
    frame.BackgroundTransparency = 0
    frame.BorderSizePixel = 0

    self:Create("UICorner", {
      CornerRadius = UDim.new(0, radius or 6)
    }, frame)

    return self:Create("UIStroke", {
      Color = Theme.BorderCard,
      Thickness = 1,
      Transparency = 0.2,
      ApplyStrokeMode = Enum.ApplyStrokeMode.Border
    }, frame)
  end

  function Custom:ApplyPillStyle(frame, radius)
    frame.BackgroundColor3 = Theme.InputBg
    frame.BackgroundTransparency = 0
    frame.BorderSizePixel = 0

    self:Create("UICorner", {
      CornerRadius = UDim.new(0, radius or 6)
    }, frame)

    return self:Create("UIStroke", {
      Color = Theme.BorderInput,
      Thickness = 1,
      Transparency = 0.15,
      ApplyStrokeMode = Enum.ApplyStrokeMode.Border
    }, frame)
  end

  function Custom:BindCardHover(trigger, cardFrame, cardStroke, activeIcon)
    local hoverInfo = TweenInfo.new(0.14, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
    local pressInfo = TweenInfo.new(0.08, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
    local isHovered = false
    trigger.MouseEnter:Connect(function()
      isHovered = true
      if cardFrame then
        TweenService:Create(cardFrame, hoverInfo, { BackgroundColor3 = Theme.CardHover }):Play()
      end
      if cardStroke then
        TweenService:Create(cardStroke, hoverInfo, { Color = Theme.BorderHover, Transparency = 0.08 }):Play()
      end
      if activeIcon then
        TweenService:Create(activeIcon, hoverInfo, { ImageColor3 = Theme.TextPrimary }):Play()
      end
    end)
    trigger.MouseLeave:Connect(function()
      isHovered = false
      if cardFrame then
        TweenService:Create(cardFrame, hoverInfo, { BackgroundColor3 = Theme.Card }):Play()
      end
      if cardStroke then
        TweenService:Create(cardStroke, hoverInfo, { Color = Theme.BorderCard, Transparency = 0.2 }):Play()
      end
      if activeIcon then
        TweenService:Create(activeIcon, hoverInfo, { ImageColor3 = Theme.TextSecondary }):Play()
      end
    end)
    trigger.MouseButton1Down:Connect(function()
      if cardFrame then
        TweenService:Create(cardFrame, pressInfo, { BackgroundColor3 = Theme.CardPress }):Play()
      end
    end)
    trigger.MouseButton1Up:Connect(function()
      if cardFrame then
        TweenService:Create(cardFrame, hoverInfo, { BackgroundColor3 = isHovered and Theme.CardHover or Theme.Card }):Play()
      end
    end)
  end

  function Custom:BindHoverHighlight(trigger, targetFrame, targetStroke, normalBgT, hoverBgT, normalStrokeT, hoverStrokeT)
    local hoverInfo = TweenInfo.new(0.14, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
    trigger.MouseEnter:Connect(function()
      if targetFrame and hoverBgT ~= nil then
        TweenService:Create(targetFrame, hoverInfo, { BackgroundTransparency = hoverBgT }):Play()
      end
      if targetStroke and hoverStrokeT ~= nil then
        TweenService:Create(targetStroke, hoverInfo, { Transparency = hoverStrokeT }):Play()
      end
    end)
    trigger.MouseLeave:Connect(function()
      if targetFrame and normalBgT ~= nil then
        TweenService:Create(targetFrame, hoverInfo, { BackgroundTransparency = normalBgT }):Play()
      end
      if targetStroke and normalStrokeT ~= nil then
        TweenService:Create(targetStroke, hoverInfo, { Transparency = normalStrokeT }):Play()
      end
    end)
  end

  function Custom:EnabledAFK()
    local sharedEnv = (type(getgenv) == "function" and getgenv()) or _G
    if typeof(sharedEnv._DynticAfkConn) == "RBXScriptConnection" then
      pcall(function()
        sharedEnv._DynticAfkConn:Disconnect()
      end)
      sharedEnv._DynticAfkConn = nil
    end

    if Player then
      sharedEnv._DynticAfkConn = Player.Idled:Connect(function()
        local cam = workspace.CurrentCamera
        local cframe = cam and cam.CFrame or CFrame.new()
        VirtualUser:CaptureController()
        VirtualUser:Button2Down(Vector2.new(0, 0), cframe)
        task.wait(1)
        VirtualUser:Button2Up(Vector2.new(0, 0), cframe)
      end)
    end
  end
end

Custom:EnabledAFK()

local dynticUiLogoAsset = nil
local dynticUiLogoFetching = false
local dynticUiLogoCallbacks = {}
local DYNTIC_UI_LOGO_URL = "https://raw.githubusercontent.com/dyntic/Hub/main/Core/Logo/Dyntic.png"
local DYNTIC_UI_LOGO_FILE = "DynticHub_Logo_v3.png"
local DYNTIC_UI_LOGO_FALLBACK = "rbxassetid://10734951367"

local function resolveCachedDynticUiLogo()
  if dynticUiLogoAsset then
    return dynticUiLogoAsset, true
  end

  if type(isfile) == "function" and type(delfile) == "function" then
    for _, legacyName in ipairs({ "SkedzHub_Logo_v1.png", "SkedzHub_Logo_v2.png", "SkedzHub_Logo_v3.png", "SkedzHub_Logo_v4.png", "DynticHub_Logo_v1.png", "DynticHub_Logo_v2.png" }) do
      local oldOk, oldExists = pcall(isfile, legacyName)
      if oldOk and oldExists then
        pcall(delfile, legacyName)
      end
    end
  end

  local customAssetFn = (type(getcustomasset) == "function" and getcustomasset)
    or (type(getsynasset) == "function" and getsynasset)
    or nil

  if customAssetFn and type(isfile) == "function" then
    local existsOk, exists = pcall(isfile, DYNTIC_UI_LOGO_FILE)
    if existsOk and exists == true then
      local assetOk, assetId = pcall(customAssetFn, DYNTIC_UI_LOGO_FILE)
      if assetOk and type(assetId) == "string" and assetId ~= "" then
        dynticUiLogoAsset = assetId
        task.spawn(function()
          pcall(function()
            game:GetService("ContentProvider"):PreloadAsync({ assetId })
          end)
        end)
        return assetId, true
      end
    end
  end

  return DYNTIC_UI_LOGO_FALLBACK, false
end

local function ensureDynticUiLogo(onReady)
  local assetId, isCustom = resolveCachedDynticUiLogo()
  if isCustom then
    return assetId, true
  end

  local customAssetFn = (type(getcustomasset) == "function" and getcustomasset)
    or (type(getsynasset) == "function" and getsynasset)
    or nil

  if not customAssetFn or type(writefile) ~= "function" then
    return DYNTIC_UI_LOGO_FALLBACK, false
  end
  if type(onReady) == "function" then
    table.insert(dynticUiLogoCallbacks, onReady)
  end
  if not dynticUiLogoFetching then
    dynticUiLogoFetching = true
    task.spawn(function()
      local ok, body = pcall(function()
        return game:HttpGet(DYNTIC_UI_LOGO_URL)
      end)
      if ok and type(body) == "string" and #body > 100 and body:sub(2, 4) == "PNG" then
        local writeOk = pcall(writefile, DYNTIC_UI_LOGO_FILE, body)
        if writeOk then
          local assetOk, loadedId = pcall(customAssetFn, DYNTIC_UI_LOGO_FILE)
          if assetOk and type(loadedId) == "string" and loadedId ~= "" then
            dynticUiLogoAsset = loadedId
            pcall(function()
              game:GetService("ContentProvider"):PreloadAsync({ loadedId })
            end)
            for _, cb in ipairs(dynticUiLogoCallbacks) do
              pcall(cb, loadedId)
            end
          end
        end
      end
      dynticUiLogoCallbacks = {}
      dynticUiLogoFetching = false
    end)
  end

  return DYNTIC_UI_LOGO_FALLBACK, false
end

local function OpenClose()
  local TargetParent = GetSafeGuiParent()
  if TargetParent:FindFirstChild("Dyntic_UI_Logo") then
      TargetParent:FindFirstChild("Dyntic_UI_Logo"):Destroy()
  end
  local ScreenGui = Custom:Create("ScreenGui", {
    Name = "Dyntic_UI_Logo",
    AutoLocalize = false,
    ZIndexBehavior = Enum.ZIndexBehavior.Sibling
  }, TargetParent)

  local Close_ImageButton = Custom:Create("ImageButton", {
    Name = "DynticToggleButton",
    BackgroundColor3 = Theme.Card,
    BackgroundTransparency = 0.04,
    BorderSizePixel = 0,
    Position = UDim2.new(0.08, 0, 0.12, 0),
    Size = UDim2.new(0, 48, 0, 48),
    Image = "",
    AutoButtonColor = false,
    ClipsDescendants = true,
    Visible = false,
  }, ScreenGui)

  Custom:Create("UIAspectRatioConstraint", {
    AspectRatio = 1,
    AspectType = Enum.AspectType.FitWithinMaxSize,
    DominantAxis = Enum.DominantAxis.Width
  }, Close_ImageButton)

  Custom:Create("UICorner", {
    Name = "MainCorner",
    CornerRadius = UDim.new(0, 12),
  }, Close_ImageButton)

  local buttonScale = Custom:Create("UIScale", {
    Scale = 1
  }, Close_ImageButton)

  local LogoImage = Custom:Create("ImageLabel", {
    Name = "LogoImage",
    AnchorPoint = Vector2.new(0.5, 0.5),
    Position = UDim2.new(0.5, 0, 0.5, 0),
    BackgroundTransparency = 1,
    ScaleType = Enum.ScaleType.Fit
  }, Close_ImageButton)

  Custom:Create("UIAspectRatioConstraint", {
    AspectRatio = 1
  }, LogoImage)

  Custom:Create("UICorner", {
    CornerRadius = UDim.new(0, 12)
  }, LogoImage)

  local initAsset, initCustom = ensureDynticUiLogo(function(loadedId)
    if Close_ImageButton and Close_ImageButton.Parent then
      Close_ImageButton.BackgroundTransparency = 1
    end
    if LogoImage and LogoImage.Parent then
      LogoImage.Image = loadedId
      LogoImage.Size = UDim2.new(1, 0, 1, 0)
      LogoImage.ImageColor3 = Color3.fromRGB(255, 255, 255)
    end
  end)
  LogoImage.Image = initAsset
  if initCustom then
    Close_ImageButton.BackgroundTransparency = 1
    LogoImage.Size = UDim2.new(1, 0, 1, 0)
    LogoImage.ImageColor3 = Color3.fromRGB(255, 255, 255)
  else
    Close_ImageButton.BackgroundTransparency = 0.04
    LogoImage.Size = UDim2.new(0, 24, 0, 24)
    LogoImage.ImageColor3 = Theme.TextSecondary
  end

  local hoverInfo = TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
  Close_ImageButton.MouseEnter:Connect(function()
    TweenService:Create(buttonScale, hoverInfo, { Scale = 1.04 }):Play()
  end)
  Close_ImageButton.MouseLeave:Connect(function()
    TweenService:Create(buttonScale, hoverInfo, { Scale = 1 }):Play()
  end)
  Close_ImageButton.MouseButton1Down:Connect(function()
    TweenService:Create(buttonScale, TweenInfo.new(0.08, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Scale = 0.95 }):Play()
  end)
  Close_ImageButton.MouseButton1Up:Connect(function()
    TweenService:Create(buttonScale, hoverInfo, { Scale = 1 }):Play()
  end)

  return Close_ImageButton
end

-- A single pointer owns the gesture until its matching release. Sliders share
-- these listeners with the title bar and restore button, independent of count.
local function createPointerRouter(track)
  local active, move, finish
  local function release()
    local done = finish
    active, move, finish = nil, nil, nil
    if done then done() end
  end
  track(UserInputService.InputChanged:Connect(function(input)
    if not active then return end
    if active.UserInputType == Enum.UserInputType.Touch then
      if input ~= active then return end
    elseif input.UserInputType ~= Enum.UserInputType.MouseMovement then
      return
    end
    move(input.Position)
  end))
  track(UserInputService.InputEnded:Connect(function(input)
    if active and (input == active or (active.UserInputType == Enum.UserInputType.MouseButton1
      and input.UserInputType == Enum.UserInputType.MouseButton1)) then
      release()
    end
  end))
  track(UserInputService.WindowFocusReleased:Connect(release))
  return function(input, onMove, onFinish)
    if active or (input.UserInputType ~= Enum.UserInputType.MouseButton1
      and input.UserInputType ~= Enum.UserInputType.Touch) then return false end
    active, move, finish = input, onMove, onFinish
    return true
  end
end

local function clampAxis(scale, offset, anchor, length, available)
  local margin = math.max(0, math.min(6, (available - length) / 2))
  local minimum = margin + anchor * length
  local maximum = available - margin - (1 - anchor) * length
  if maximum < minimum then return (anchor - scale) * available end
  local origin = scale * available
  return math.clamp(origin + offset, minimum, maximum) - origin
end

local function constrainPosition(object, pos)
  local parent = object.Parent
  if not parent then return end
  local area, size, anchor = parent.AbsoluteSize, object.AbsoluteSize, object.AnchorPoint
  if area.X <= 0 or area.Y <= 0 then return end
  object.Position = UDim2.new(
    pos.X.Scale, clampAxis(pos.X.Scale, pos.X.Offset, anchor.X, size.X, area.X),
    pos.Y.Scale, clampAxis(pos.Y.Scale, pos.Y.Offset, anchor.Y, size.Y, area.Y)
  )
end

local function makeDraggable(handle, object, capture, isButton)
  handle.InputBegan:Connect(function(input)
    local origin, start = input.Position, object.Position
    local captured = capture(input, function(position)
      local delta = position - origin
      if isButton and delta.Magnitude > 6 then handle:SetAttribute("WasDragged", true) end
      constrainPosition(object, UDim2.new(start.X.Scale, start.X.Offset + delta.X,
        start.Y.Scale, start.Y.Offset + delta.Y))
    end)
    if captured and isButton then handle:SetAttribute("WasDragged", false) end
  end)
end

local function fitWindow(viewport, requested, tabWidth)
  if viewport.X <= 0 or viewport.Y <= 0 then
    return requested or UDim2.fromOffset(550, 315), 1
  end
  local availableX = math.max(1, viewport.X - 24)
  local availableY = math.max(1, viewport.Y - 24)
  local size = requested
  if not size then
    -- Preserve room for a slider, its text and the tab rail before scaling.
    local minimumWidth = math.min(550, math.max(484, tabWidth + 360))
    size = UDim2.fromOffset(math.clamp(math.floor(availableX / 0.72), minimumWidth, 550), 315)
  end
  local width = math.max(1, viewport.X * size.X.Scale + size.X.Offset)
  local height = math.max(1, viewport.Y * size.Y.Scale + size.Y.Offset)
  return size, math.min(1, availableX / width, availableY / height)
end

local function CircleClick(button, input)
  if not button.Parent then return end
  local width = math.max(1, button.AbsoluteSize.X)
  local height = math.max(1, button.AbsoluteSize.Y)
  local x, y = 0.5, 0.5
  if input and (input.UserInputType == Enum.UserInputType.Touch
    or input.UserInputType == Enum.UserInputType.MouseButton1) then
    x = math.clamp((input.Position.X - button.AbsolutePosition.X) / width, 0, 1)
    y = math.clamp((input.Position.Y - button.AbsolutePosition.Y) / height, 0, 1)
  end
  button.ClipsDescendants = true
  local circle = Custom:Create("ImageLabel", {
    Name = "Circle",
    Image = "rbxassetid://106471194043211",
    ImageColor3 = Theme.AccentSoft,
    ImageTransparency = 0.9,
    BackgroundTransparency = 1,
    AnchorPoint = Vector2.new(0.5, 0.5),
    Position = UDim2.fromScale(x, y),
    Size = UDim2.fromScale(0, 0),
    ZIndex = 10
  }, button)
  local diameter = math.max(width, height) * 1.45
  local tween = TweenService:Create(circle, TweenInfo.new(0.36, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
    Size = UDim2.fromScale(diameter / width, diameter / height),
    Position = UDim2.fromScale(0.5, 0.5),
    ImageTransparency = 1
  })
  tween.Completed:Once(function()
    if circle.Parent then circle:Destroy() end
  end)
  tween:Play()
end

-- Generated from UI-Library/Notif by tools/sync-notifications.cjs.
-- Shared holder
local function ensureNotificationHolder(parent, transient)
    if not parent then return nil end
    -- Preserve the original name for clients that already mounted Core/Notif/Holder.
    local root = parent:FindFirstChild("STX_Nofitication")
    if root then
        if not transient then root:SetAttribute("DynticTransient", nil) end
        return root
    end

    root = Instance.new("ScreenGui")
    root.Name = "STX_Nofitication"
    root.AutoLocalize = false
    root.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
    root.ResetOnSpawn = false
    if transient then root:SetAttribute("DynticTransient", true) end

    local layout = Instance.new("UIListLayout")
    layout.Name = "STX_NofiticationUIListLayout"
    layout.HorizontalAlignment = Enum.HorizontalAlignment.Right
    layout.SortOrder = Enum.SortOrder.LayoutOrder
    layout.VerticalAlignment = Enum.VerticalAlignment.Bottom
    layout.Parent = root
    root.Parent = parent
    return root
end
-- End shared holder

-- Shared cards
local function createNotificationService(getNotificationGui)
    local Notification = {}
    local ActiveHandles = {}

    local function resolveFont(name, fallback)
        local ok, font = pcall(function()
            return Enum.Font[name]
        end)
        return (ok and font) or fallback
    end

    local NotifFonts = {
        Bold = resolveFont("BuilderSansBold", Enum.Font.SourceSansBold),
        Medium = resolveFont("BuilderSansMedium", Enum.Font.SourceSansSemibold),
    }

    local TweenService = game:GetService("TweenService")
    local function tween(target, duration, goals, style)
        return TweenService:Create(target, TweenInfo.new(duration, style or Enum.EasingStyle.Quad, Enum.EasingDirection.Out), goals)
    end

    function Notification:DismissAll()
        local handles = {}
        for handle in pairs(ActiveHandles) do
            table.insert(handles, handle)
        end
        for _, handle in ipairs(handles) do
            if type(handle.Dismiss) == "function" then
                pcall(handle.Dismiss, handle)
            end
        end
    end

    function Notification:Notify(message, options, extra)
        local GUI = getNotificationGui()
        if not GUI then return nil end
        message = type(message) == "table" and message or {}
        options = type(options) == "table" and options or {}
        local SelectedType = string.lower(tostring(options.Type or "default"))
        if SelectedType ~= "image" and SelectedType ~= "option" then SelectedType = "default" end
        local title = tostring(message.Title or "")
        local description = tostring(message.Description or "")
        local duration = tonumber(options.Time) or 5
        local animationTime = tonumber(options.AnimationTime) or 0.22
        if animationTime ~= animationTime then animationTime = 0.22 end
        animationTime = math.clamp(animationTime, 0.05, 1)
        if duration ~= duration or duration == math.huge then duration = 5 end
        duration = math.max(0, duration)

        -- A repeated text event refreshes its existing card. Interactive prompts remain independent.
        if SelectedType == "default" then
            for existing, card in pairs(ActiveHandles) do
                if card.kind == "default" and existing.Instance.Parent == GUI
                    and card.title == title and card.description == description then
                    card.restart(duration)
                    return existing
                end
            end
        end
        local ambientShadow = Instance.new("ImageLabel")
        local Window = Instance.new("Frame")
        local Outline_A = Instance.new("Frame")
        local WindowTitle = Instance.new("TextLabel")
        local WindowDescription = Instance.new("TextLabel")

        ambientShadow.Name = "ambientShadow"
        ambientShadow.Parent = GUI
        ambientShadow.AutoLocalize = false
        ambientShadow.AnchorPoint = Vector2.new(0.5, 0.5)
        ambientShadow.BackgroundTransparency = 1.000
        ambientShadow.BorderSizePixel = 0
        ambientShadow.Position = UDim2.new(0.91525954, 0, 0.936809778, 0)
        ambientShadow.Size = UDim2.new(0, 0, 0, 0)
        ambientShadow.Image = "rbxassetid://1316045217"
        ambientShadow.ImageColor3 = Color3.fromRGB(0, 0, 0)
        ambientShadow.ImageTransparency = 0.400
        ambientShadow.ScaleType = Enum.ScaleType.Slice
        ambientShadow.SliceCenter = Rect.new(10, 10, 118, 118)

        local rawOutline = options.OutlineColor
        local isLegacyGray = typeof(rawOutline) == "Color3"
            and math.abs(rawOutline.R - (100 / 255)) < 0.02
            and math.abs(rawOutline.G - (100 / 255)) < 0.02
            and math.abs(rawOutline.B - (100 / 255)) < 0.02
        local isLegacyBrightBlue = typeof(rawOutline) == "Color3"
            and math.abs(rawOutline.R - (78 / 255)) < 0.02
            and math.abs(rawOutline.G - (148 / 255)) < 0.02
            and math.abs(rawOutline.B - (255 / 255)) < 0.02
        local resolvedOutline = (typeof(rawOutline) == "Color3" and not isLegacyGray and not isLegacyBrightBlue)
            and rawOutline
            or Color3.fromRGB(79, 134, 236)

        Window.Name = "Window"
        Window.Parent = ambientShadow
        Window.AutoLocalize = false
        Window.BackgroundColor3 = Color3.fromRGB(11, 15, 23)
        Window.BorderSizePixel = 0
        Window.ClipsDescendants = true
        Window.Position = UDim2.new(0, 5, 0, 5)
        Window.Size = UDim2.new(0, 230, 0, 80)
        Window.ZIndex = 2

        local WindowCorner = Instance.new("UICorner")
        WindowCorner.CornerRadius = UDim.new(0, 7)
        WindowCorner.Parent = Window

        local WindowStroke = Instance.new("UIStroke")
        WindowStroke.Color = Color3.fromRGB(38, 48, 68)
        WindowStroke.Thickness = 1
        WindowStroke.Transparency = 0.22
        WindowStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
        WindowStroke.Parent = Window

        Outline_A.Name = "Outline_A"
        Outline_A.Parent = Window
        Outline_A.AutoLocalize = false
        Outline_A.BackgroundColor3 = resolvedOutline
        Outline_A.BorderSizePixel = 0
        Outline_A.Position = UDim2.new(0, 0, 0, 25)
        Outline_A.Size = UDim2.new(0, 230, 0, 2)
        Outline_A.ZIndex = 5

        local OutlineCorner = Instance.new("UICorner")
        OutlineCorner.CornerRadius = UDim.new(1, 0)
        OutlineCorner.Parent = Outline_A

        WindowTitle.Name = "WindowTitle"
        WindowTitle.Parent = Window
        WindowTitle.AutoLocalize = false
        WindowTitle.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
        WindowTitle.BackgroundTransparency = 1.000
        WindowTitle.BorderColor3 = Color3.fromRGB(27, 42, 53)
        WindowTitle.BorderSizePixel = 0
        WindowTitle.Position = UDim2.new(0, 8, 0, 2)
        WindowTitle.Size = UDim2.new(0, 222, 0, 22)
        WindowTitle.ZIndex = 4
        WindowTitle.Font = NotifFonts.Bold
        WindowTitle.TextTruncate = Enum.TextTruncate.AtEnd
        WindowTitle.Text = title
        WindowTitle.TextColor3 = Color3.fromRGB(230, 237, 248)
        WindowTitle.TextSize = 13.000
        WindowTitle.TextXAlignment = Enum.TextXAlignment.Left

        WindowDescription.Name = "WindowDescription"
        WindowDescription.Parent = Window
        WindowDescription.AutoLocalize = false
        WindowDescription.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
        WindowDescription.BackgroundTransparency = 1.000
        WindowDescription.BorderColor3 = Color3.fromRGB(27, 42, 53)
        WindowDescription.BorderSizePixel = 0
        WindowDescription.Position = UDim2.new(0, 8, 0, 34)
        WindowDescription.Size = UDim2.new(0, 216, 0, 40)
        WindowDescription.ZIndex = 4
        WindowDescription.Font = NotifFonts.Medium
        WindowDescription.Text = description
        WindowDescription.TextColor3 = Color3.fromRGB(150, 164, 188)
        WindowDescription.TextSize = 13.000
        WindowDescription.TextWrapped = true
        WindowDescription.AutomaticSize = Enum.AutomaticSize.Y
        WindowDescription.TextXAlignment = Enum.TextXAlignment.Left
        WindowDescription.TextYAlignment = Enum.TextYAlignment.Top

        local dismissed = false
        local timer, countdown, opening
        local handle = { Instance = ambientShadow }

        local function stopCountdown()
            if timer then task.cancel(timer) end
            if countdown then countdown:Cancel() end
            timer, countdown = nil, nil
        end

        local function release()
            dismissed = true
            if opening then opening:Cancel() end
            opening = nil
            ActiveHandles[handle] = nil
            stopCountdown()
        end
        ambientShadow.Destroying:Connect(release)

        function handle:Dismiss()
            if dismissed then return false end
            release()
            if not ambientShadow.Parent then return false end
            local closing = tween(ambientShadow, animationTime, { Size = UDim2.fromOffset(0, 0) })
            closing.Completed:Once(function()
                if not ambientShadow.Parent then return end
                ambientShadow:Destroy()
                if GUI.Parent and GUI:GetAttribute("DynticTransient") and #GUI:GetChildren() == 1 then
                    GUI:Destroy()
                end
            end)
            closing:Play()
            return true
        end
        handle.Close = handle.Dismiss

        local function restart(seconds)
            stopCountdown()
            Outline_A.Size = UDim2.fromOffset(230, 2)
            if seconds > 0 then
                countdown = tween(Outline_A, seconds, { Size = UDim2.fromOffset(0, 2) }, Enum.EasingStyle.Linear)
                countdown:Play()
            end
            timer = task.delay(seconds, function()
                timer = nil
                handle:Dismiss()
            end)
        end
        ActiveHandles[handle] = { kind = SelectedType, title = title, description = description, restart = restart }

        local hasOptions = SelectedType == "option"
        local baseHeight = hasOptions and 100 or 80
        local function resize(animate)
            if dismissed or not ambientShadow.Parent then return end
            local textHeight = math.max(40, math.ceil(WindowDescription.TextBounds.Y))
            local height = baseHeight + textHeight - 40
            Window.Size = UDim2.fromOffset(230, height)
            local size = UDim2.fromOffset(240, height + 10)
            if animate then
                opening = tween(ambientShadow, animationTime, { Size = size })
                opening:Play()
            else
                if opening then opening:Cancel() end
                opening = nil
                ambientShadow.Size = size
            end
        end

        if SelectedType == "image" then
            WindowTitle.Position = UDim2.new(0, 24, 0, 2)
            WindowTitle.Size = UDim2.fromOffset(200, 22)
            local ImageButton = Instance.new("ImageButton")
            ImageButton.Parent = Window
            ImageButton.AutoLocalize = false
            ImageButton.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
            ImageButton.BackgroundTransparency = 1.000
            ImageButton.BorderSizePixel = 0
            ImageButton.Position = UDim2.new(0, 4, 0, 4)
            ImageButton.Size = UDim2.new(0, 18, 0, 18)
            ImageButton.ZIndex = 5
            ImageButton.AutoButtonColor = false
            ImageButton.Image = (extra and extra.Image) or ""
            ImageButton.ImageColor3 = (extra and extra.ImageColor) or Color3.fromRGB(255, 255, 255)
        elseif hasOptions then
            local Uncheck = Instance.new("ImageButton")
            local Check = Instance.new("ImageButton")

            Uncheck.Name = "Uncheck"
            Uncheck.Parent = Window
            Uncheck.AutoLocalize = false
            Uncheck.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
            Uncheck.BackgroundTransparency = 1.000
            Uncheck.BorderSizePixel = 0
            Uncheck.Position = UDim2.new(0, 7, 1, -24)
            Uncheck.Size = UDim2.new(0, 18, 0, 18)
            Uncheck.ZIndex = 5
            Uncheck.AutoButtonColor = false
            Uncheck.Image = "http://www.roblox.com/asset/?id=6031094678"
            Uncheck.ImageColor3 = Color3.fromRGB(212, 86, 92)

            Check.Name = "Check"
            Check.Parent = Window
            Check.AutoLocalize = false
            Check.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
            Check.BackgroundTransparency = 1.000
            Check.BorderSizePixel = 0
            Check.Position = UDim2.new(0, 28, 1, -24)
            Check.Size = UDim2.new(0, 18, 0, 18)
            Check.ZIndex = 5
            Check.AutoButtonColor = false
            Check.Image = "http://www.roblox.com/asset/?id=6031094667"
            Check.ImageColor3 = Color3.fromRGB(74, 176, 126)

            local function choose(accepted)
                if not handle:Dismiss() then return end
                if extra and extra.Callback then pcall(extra.Callback, accepted) end
            end
            Uncheck.Activated:Connect(function() choose(false) end)
            Check.Activated:Connect(function() choose(true) end)
        end

        resize(true)
        WindowDescription:GetPropertyChangedSignal("TextBounds"):Connect(function() resize(false) end)
        restart(duration)
        return handle
    end

    return Notification
end
-- End shared cards

local activeWindow
local notifications
local standaloneNotifications
local ownedNotices = setmetatable({}, { __mode = "k" })

local function notificationProvider()
  if notifications then return notifications end
  if not standaloneNotifications then
    standaloneNotifications = createNotificationService(function()
      return ensureNotificationHolder(GetSafeGuiParent(), true)
    end)
  end
  return standaloneNotifications
end

local function closeWindowNotices()
  notifications = nil
  for handle in pairs(ownedNotices) do
    ownedNotices[handle] = nil
    local close = handle.Dismiss or handle.Close
    if type(close) == "function" then pcall(close, handle) end
  end
end

-- Backward-compatible adapter. Each request goes to exactly one Core/Notif provider.
function Dyntic_Library:SetNotification(Config)
  Config = type(Config) == "table" and Config or {}
  local title = tostring(Config[1] or Config.Title or "")
  local description = tostring(Config[2] or Config.Description or "")
  local content = tostring(Config[3] or Config.Content or "")
  if description == "" then
    description = content
  elseif content ~= "" and description ~= content then
    description ..= "\n" .. content
  end

  local provider = notificationProvider()
  local ok, handle = pcall(provider.Notify, provider, {
    Title = title,
    Description = description
  }, {
    Type = "default",
    Time = tonumber(Config[6] or Config.Delay) or 5,
    AnimationTime = tonumber(Config[5] or Config.Time)
  })
  if not ok or type(handle) ~= "table" then return nil end
  ownedNotices[handle] = true
  return handle
end

local ConfigManagerModule = {}
do
  local CONFIG_ROOT_FOLDER = "DynticHub"
  local CONFIG_SUB_FOLDER = "DynticHub/Configs"
  local AUTOLOAD_FILENAME = "_autoload.json"
  local MAX_PROFILE_NAME_LEN = 40
  local CONFIG_VERSION = 1

  local function trimString(value)
    return (tostring(value == nil and "" or value):gsub("^%s+", ""):gsub("%s+$", ""))
  end

  local function cleanKeySegment(value, fallback)
    local cleaned = trimString(value):gsub("[%c]+", " "):gsub("%s+", " ")
    if cleaned == "" then
      return fallback or "Untitled"
    end
    return cleaned
  end

  local function deepCopy(val, seen)
    if type(val) ~= "table" then
      return val
    end
    seen = seen or {}
    if seen[val] then
      return seen[val]
    end
    local copy = {}
    seen[val] = copy
    for k, v in pairs(val) do
      copy[deepCopy(k, seen)] = deepCopy(v, seen)
    end
    return copy
  end

  local function normalizeDropdownValue(val, isMulti)
    local result = {}
    local seen = {}
    local function push(item)
      if item == nil then
        return
      end
      local s = tostring(item)
      if s ~= "" and not seen[s] then
        seen[s] = true
        table.insert(result, s)
      end
    end

    if type(val) == "string" then
      push(val)
    elseif type(val) == "table" then
      for _, item in ipairs(val) do
        if type(item) == "string" or type(item) == "number" then
          push(item)
        end
      end
    end

    if not isMulti and #result > 1 then
      return { result[1] }
    end
    return result
  end

  local function sanitizeFolderName(raw)
    local cleaned = trimString(raw)
    cleaned = cleaned:gsub('[\\/:%*%?"<>|%c]', "")
    cleaned = trimString(cleaned)
    if cleaned == "" or cleaned == "." or cleaned == ".." then
      return nil
    end
    if #cleaned > 64 then
      cleaned = trimString(cleaned:sub(1, 64))
    end
    if cleaned == "" or cleaned == "." or cleaned == ".." then
      return nil
    end
    return cleaned
  end

  local function sanitizeProfileName(raw): (string?, string?)
    local cleaned = trimString(raw)
    cleaned = cleaned:gsub('[\\/:%*%?"<>|%c]', "")
    cleaned = trimString(cleaned)
    if cleaned == "" then
      return nil, "Profile name cannot be empty."
    end
    if cleaned == "." or cleaned == ".." then
      return nil, "Profile name cannot be '.' or '..'."
    end
    if string.lower(cleaned) == "_autoload" then
      return nil, "'_autoload' is a reserved internal name."
    end
    if #cleaned > MAX_PROFILE_NAME_LEN then
      cleaned = trimString(cleaned:sub(1, MAX_PROFILE_NAME_LEN))
      if cleaned == "" or cleaned == "." or cleaned == ".." or string.lower(cleaned) == "_autoload" then
        return nil, "Profile name is invalid after length limit."
      end
    end
    return cleaned, nil
  end

  local function resolveExecFn(directRef, keyName)
    if type(directRef) == "function" then
      return directRef
    end
    if type(getgenv) == "function" then
      local ok, env = pcall(getgenv)
      if ok and type(env) == "table" and type(env[keyName]) == "function" then
        return env[keyName]
      end
    end
    return nil
  end

  local function getFsApi()
    local api = {
      isfolder = resolveExecFn(isfolder, "isfolder"),
      makefolder = resolveExecFn(makefolder, "makefolder"),
      isfile = resolveExecFn(isfile, "isfile"),
      readfile = resolveExecFn(readfile, "readfile"),
      writefile = resolveExecFn(writefile, "writefile"),
      delfile = resolveExecFn(delfile, "delfile"),
      listfiles = resolveExecFn(listfiles, "listfiles"),
      setclipboard = resolveExecFn(setclipboard, "setclipboard")
        or resolveExecFn(toclipboard, "toclipboard")
        or resolveExecFn(set_clipboard, "set_clipboard")
    }
    api.canRead = (api.isfile ~= nil and api.readfile ~= nil)
    api.canWrite = (api.writefile ~= nil)
    api.canFolder = (api.isfolder ~= nil and api.makefolder ~= nil)
    api.canList = (api.listfiles ~= nil)
    api.canDelete = (api.delfile ~= nil)
    api.canClipboard = (api.setclipboard ~= nil)
    api.supported = (api.canRead and api.canWrite and api.canFolder and api.canList)
    return api
  end

  local function ensureGameFolder(fs, gameDir)
    if not fs.canFolder then
      return false, "Folder access is unavailable."
    end
    local segments = { CONFIG_ROOT_FOLDER, CONFIG_SUB_FOLDER, gameDir }
    for _, folderPath in ipairs(segments) do
      local okExists, exists = pcall(fs.isfolder, folderPath)
      if not okExists or exists ~= true then
        local okMake, result = pcall(fs.makefolder, folderPath)
        if not okMake or result == false then
          local recheckOk, recheckExists = pcall(fs.isfolder, folderPath)
          if not recheckOk or recheckExists ~= true then
            return false, "Could not create the configuration folder."
          end
        end
      end
    end
    return true, nil
  end

  local function safeJsonEncode(payload)
    local ok, result = pcall(HttpService.JSONEncode, HttpService, payload)
    if not ok or type(result) ~= "string" then
      return nil, "Could not export this configuration."
    end
    return result, nil
  end

  local function safeJsonDecode(rawText)
    if type(rawText) ~= "string" or trimString(rawText) == "" then
      return nil, "Config data is empty."
    end
    local ok, decoded = pcall(HttpService.JSONDecode, HttpService, rawText)
    if not ok or type(decoded) ~= "table" then
      return nil, "Invalid or corrupted JSON format."
    end
    return decoded, nil
  end

  -- Older exports can omit metadata. Reject incompatible metadata before any callbacks run.
  local function decodeSnapshot(raw, allowCrossPlace)
    local decoded, err = safeJsonDecode(raw)
    if not decoded then return nil, err end
    if decoded.version ~= nil and tonumber(decoded.version) ~= CONFIG_VERSION then
      return nil, "This configuration version is not supported."
    end
    if decoded.placeId ~= nil then
      local placeId = tonumber(decoded.placeId)
      if not placeId or placeId < 0 or placeId % 1 ~= 0 then
        return nil, "This configuration has an invalid place ID."
      end
      if not allowCrossPlace and placeId ~= game.PlaceId then
        return nil, "This configuration belongs to a different place."
      end
    end
    if type(decoded.values) ~= "table" then
      return nil, "This configuration is missing its settings."
    end
    for key in pairs(decoded.values) do
      if type(key) ~= "string" then return nil, "Invalid configuration format." end
    end
    return decoded.values
  end

  ConfigManagerModule.trim = trimString
  ConfigManagerModule.deepCopy = deepCopy
  ConfigManagerModule.normalizeDropdownValue = normalizeDropdownValue

  local ManagerProto = {}
  ManagerProto.__index = ManagerProto

  function ManagerProto:notify(title, desc, content, delay)
    if self.destroyed then
      return
    end
    if type(self.notifyFn) == "function" then
      pcall(self.notifyFn, title or "Config Manager", desc or "", content or "", delay or 3.5)
    end
  end

  function ManagerProto:noteActivity(isCredits)
    if self.destroyed then return end
    self.lastActivityClock = os.clock()
    if isCredits then self.hasCreditsTab = true end
    self:scheduleLifecycle()
  end

  function ManagerProto:markUIReady()
    if self.destroyed then return end
    self.uiReady = true
    self:noteActivity(false)
  end

  function ManagerProto:registerControl(entryOpts)
    if self.destroyed or type(entryOpts) ~= "table" then
      return nil
    end
    local tabSeg = cleanKeySegment(entryOpts.tabName, "Tab")
    local secSeg = cleanKeySegment(entryOpts.sectionName, "Section")
    local titleSeg = cleanKeySegment(entryOpts.title, entryOpts.controlType or "Control")

    local baseKey
    if type(entryOpts.flag) == "string" and trimString(entryOpts.flag) ~= "" then
      baseKey = trimString(entryOpts.flag)
    else
      baseKey = tabSeg .. "/" .. secSeg .. "/" .. titleSeg
    end

    local finalKey = baseKey
    if self.registryByKey[finalKey] then
      local idx = (self.keyCounts[baseKey] or 1) + 1
      finalKey = baseKey .. " (" .. tostring(idx) .. ")"
      while self.registryByKey[finalKey] do
        idx += 1
        finalKey = baseKey .. " (" .. tostring(idx) .. ")"
      end
      self.keyCounts[baseKey] = idx
    else
      self.keyCounts[baseKey] = 1
    end

    local record = {
      key = finalKey,
      type = entryOpts.controlType,
      controlRef = entryOpts.controlRef,
      defaultValue = deepCopy(entryOpts.defaultValue),
      multi = (entryOpts.multi == true),
      order = #self.registry + 1
    }
    table.insert(self.registry, record)
    self.registryByKey[finalKey] = record

    if self.configTabMounted and not self.statusQueued then
      self.statusQueued = true
      task.defer(function()
        self.statusQueued = false
        self:updateStatusDisplay()
      end)
    end

    return record
  end

  function ManagerProto:getProfilePath(profileName)
    return self.gameDir .. "/" .. profileName .. ".json"
  end

  function ManagerProto:getAutoloadPath()
    return self.gameDir .. "/" .. AUTOLOAD_FILENAME
  end

  function ManagerProto:listConfigs()
    if self.destroyed then return {} end
    local fs = getFsApi()
    if not fs.canFolder or not fs.canList then
      return {}
    end
    local okExists, exists = pcall(fs.isfolder, self.gameDir)
    if not okExists or exists ~= true then
      return {}
    end
    local okList, files = pcall(fs.listfiles, self.gameDir)
    if not okList or type(files) ~= "table" then
      return {}
    end
    local profiles = {}
    local seen = {}
    for _, filePath in ipairs(files) do
      if type(filePath) == "string" then
        local normalized = filePath:gsub("\\", "/")
        local base = normalized:match("([^/]+)$") or normalized
        if #base > 5 and string.lower(base:sub(-5)) == ".json" then
          local rawName = base:sub(1, #base - 5)
          local cleanName = sanitizeProfileName(rawName)
          if cleanName and not seen[cleanName] then
            seen[cleanName] = true
            table.insert(profiles, cleanName)
          end
        end
      end
    end
    table.sort(profiles, function(a, b)
      local la, lb = string.lower(a), string.lower(b)
      if la ~= lb then
        return la < lb
      end
      return a < b
    end)
    return profiles
  end

  function ManagerProto:getAutoloadInfo()
    local fs = getFsApi()
    if not fs.canRead then
      return { enabled = false, profile = "" }
    end
    local autoPath = self:getAutoloadPath()
    local okFile, exists = pcall(fs.isfile, autoPath)
    if not okFile or exists ~= true then
      return { enabled = false, profile = "" }
    end
    local okRead, raw = pcall(fs.readfile, autoPath)
    if not okRead or type(raw) ~= "string" then
      return { enabled = false, profile = "" }
    end
    local decoded = safeJsonDecode(raw)
    if type(decoded) ~= "table" then
      return { enabled = false, profile = "" }
    end
    local enabled = (decoded.enabled == true)
    local prof = sanitizeProfileName(decoded.profile or "") or ""
    if not enabled or prof == "" then
      return { enabled = false, profile = "" }
    end
    return { enabled = true, profile = prof }
  end

  function ManagerProto:buildSnapshot()
    local values = {}
    for _, rec in ipairs(self.registry) do
      local ref = rec.controlRef
      if ref ~= nil then
        if rec.type == "Toggle" then
          values[rec.key] = (ref.Value == true)
        elseif rec.type == "Slider" then
          local num = tonumber(ref.Value)
          if num and num == num and num ~= math.huge and num ~= -math.huge then
            values[rec.key] = num
          else
            values[rec.key] = rec.defaultValue
          end
        elseif rec.type == "Input" then
          local liveStr = (type(ref.GetRawText) == "function") and ref:GetRawText() or ref.Value
          values[rec.key] = tostring(liveStr == nil and "" or liveStr)
        elseif rec.type == "Dropdown" then
          values[rec.key] = normalizeDropdownValue(ref.Value, rec.multi)
        end
      end
    end

    return {
      version = CONFIG_VERSION,
      placeId = game.PlaceId,
      title = self.windowTitle,
      savedAt = os.time(),
      values = values
    }
  end

  local function normalizeSetting(rec, value)
    if rec.type == "Toggle" then
      if type(value) == "boolean" then return value end
    elseif rec.type == "Input" then
      if type(value) == "string" or type(value) == "number" then return tostring(value) end
    elseif rec.type == "Slider" then
      local num = tonumber(value)
      if num and num == num and math.abs(num) < math.huge then return num end
    elseif rec.type == "Dropdown" then
      if type(value) == "table" then
        for index, item in pairs(value) do
          if type(index) ~= "number" or index % 1 ~= 0 or index < 1 or index > #value then return nil end
          if type(item) ~= "string" and type(item) ~= "number" then return nil end
        end
      elseif type(value) ~= "string" then
        return nil
      end
      return normalizeDropdownValue(value, rec.multi)
    end
    return nil
  end

  local function applySetting(rec, rawValue, resetting, stats)
    local ref = rec.controlRef
    local value = normalizeSetting(rec, rawValue)
    if value == nil or not ref or type(ref.Set) ~= "function" then
      stats.skipped += 1
      return
    end
    if rec.type == "Toggle" and ref.Value == value and not rec.retry then
      stats.matched += 1
      return
    end

    local previous = ref._configApplied
    if rec.type == "Dropdown" then ref._configApplied = not resetting end
    local ok, result = pcall(ref.Set, ref, value)
    if ok and result ~= false then
      rec.retry = nil
      stats.applied += 1
    else
      rec.retry = true
      if rec.type == "Dropdown" then ref._configApplied = previous end
      stats.failed += 1
    end
  end

  function ManagerProto:applyValues(valuesMap, resetting)
    if self.destroyed then return false, "Window has been closed." end
    if self.isLoadingConfig then return false, "A configuration is already being applied." end
    self.isLoadingConfig = true
    local stats = { applied = 0, matched = 0, skipped = 0, failed = 0 }
    local count = #self.registry

    -- Reset stops toggles first. Normal loads apply inputs before either toggle pass.
    local function applyGroup(group)
      for i = 1, count do
        if self.destroyed then return end
        local rec = self.registry[i]
        local value = valuesMap[rec.key]
        if resetting then value = rec.defaultValue end
        if value ~= nil then
          local kind = "controls"
          if rec.type == "Toggle" then kind = value == true and "enable" or "disable" end
          if kind == group then applySetting(rec, value, resetting, stats) end
        end
      end
    end
    local ok = pcall(function()
      if resetting then applyGroup("disable") end
      applyGroup("controls")
      if not resetting then applyGroup("disable") end
      applyGroup("enable")
    end)
    self.isLoadingConfig = false
    if self.destroyed then return false, "Window has been closed." end
    stats.synced = stats.applied + stats.matched
    if not ok then
      self.loadedProfile = "Incomplete"
      self:updateStatusDisplay()
      return false, "Could not finish applying the configuration.", stats
    end
    if stats.failed > 0 or stats.skipped > 0 then
      self.loadedProfile = "Incomplete"
      self:updateStatusDisplay()
      return false, "Some settings could not be applied. " .. stats.synced .. " synced, "
        .. stats.failed .. " failed, " .. stats.skipped .. " skipped.", stats
    end
    if not resetting and stats.synced == 0 and next(valuesMap) ~= nil then
      return false, "No matching settings were found in this window.", stats
    end
    return true, nil, stats
  end

  function ManagerProto:saveConfig(profileName)
    if self.destroyed then return false, "Window has been closed." end
    local fs = getFsApi()
    if not fs.canFolder or not fs.canWrite then
      return false, "Saving files is unavailable."
    end
    local cleanName, nameErr = sanitizeProfileName(profileName)
    if not cleanName then
      return false, nameErr
    end
    local okDir, dirErr = ensureGameFolder(fs, self.gameDir)
    if not okDir then
      return false, dirErr
    end

    local snapshot = self:buildSnapshot()
    local encoded, encErr = safeJsonEncode(snapshot)
    if not encoded then
      return false, encErr
    end

    local filePath = self:getProfilePath(cleanName)
    local okWrite, writeErr = pcall(fs.writefile, filePath, encoded)
    if not okWrite or writeErr == false then
      return false, "Could not save the configuration."
    end

    self.loadedProfile = cleanName
    self:refreshConfigUI(cleanName)
    return true, "Saved profile '" .. cleanName .. "' (" .. tostring(#self.registry) .. " settings)."
  end

  function ManagerProto:loadConfig(profileName)
    if self.destroyed then return false, "Window has been closed." end
    local fs = getFsApi()
    if not fs.canRead then
      return false, "Reading files is unavailable."
    end
    local cleanName, nameErr = sanitizeProfileName(profileName)
    if not cleanName then
      return false, nameErr
    end

    local filePath = self:getProfilePath(cleanName)
    local okExists, exists = pcall(fs.isfile, filePath)
    if not okExists or exists ~= true then
      return false, "Profile '" .. cleanName .. "' was not found."
    end

    local okRead, raw = pcall(fs.readfile, filePath)
    if not okRead or type(raw) ~= "string" then
      return false, "Failed to read profile '" .. cleanName .. "'."
    end

    local values, decErr = decodeSnapshot(raw, self.allowCrossPlace)
    if not values then return false, decErr end
    local okApply, applyErr, stats = self:applyValues(values)
    if not okApply then
      return false, applyErr
    end

    self.loadedProfile = cleanName
    self:updateStatusDisplay()
    local synced = stats and stats.synced or 0
    local updated = stats and stats.applied or 0
    return true, "Loaded profile '" .. cleanName .. "' (" .. tostring(updated) .. " updated, " .. tostring(synced) .. " synced)."
  end

  function ManagerProto:deleteConfig(profileName)
    if self.destroyed then return false, "Window has been closed." end
    local fs = getFsApi()
    if not fs.canDelete or not fs.canRead then
      return false, "Deleting files is unavailable."
    end
    local cleanName, nameErr = sanitizeProfileName(profileName)
    if not cleanName then
      return false, nameErr
    end

    local filePath = self:getProfilePath(cleanName)
    local okExists, exists = pcall(fs.isfile, filePath)
    if not okExists or exists ~= true then
      return false, "Profile '" .. cleanName .. "' does not exist."
    end

    local okDel, delErr = pcall(fs.delfile, filePath)
    if not okDel or delErr == false then
      return false, "Could not delete the configuration."
    end

    local autoInfo = self:getAutoloadInfo()
    local clearedAutoload
    local lowerName = string.lower(cleanName)
    if autoInfo.enabled and string.lower(autoInfo.profile) == lowerName then
      clearedAutoload = self:clearAutoloadConfig()
    end

    if self.loadedProfile and string.lower(self.loadedProfile) == lowerName then
      self.loadedProfile = "None"
    end
    if self.selectedDropdownProfile and string.lower(self.selectedDropdownProfile) == lowerName then
      self.selectedDropdownProfile = nil
    end

    self:refreshConfigUI(nil)
    if clearedAutoload == false then
      return false, "Profile deleted, but Auto-Load could not be disabled."
    end
    if clearedAutoload then
      return true, "Deleted profile '" .. cleanName .. "' and cleared Auto-Load."
    end
    return true, "Deleted profile '" .. cleanName .. "'."
  end

  function ManagerProto:setAutoloadConfig(profileName)
    if self.destroyed then return false, "Window has been closed." end
    local fs = getFsApi()
    if not fs.canFolder or not fs.canWrite or not fs.canRead then
      return false, "Auto-Load storage is unavailable."
    end
    local cleanName, nameErr = sanitizeProfileName(profileName)
    if not cleanName then
      return false, nameErr
    end

    local profilePath = self:getProfilePath(cleanName)
    local okExists, exists = pcall(fs.isfile, profilePath)
    if not okExists or exists ~= true then
      return false, "Profile '" .. cleanName .. "' must be saved before setting Auto-Load."
    end

    local okDir, dirErr = ensureGameFolder(fs, self.gameDir)
    if not okDir then
      return false, dirErr
    end

    local encoded, encErr = safeJsonEncode({
      enabled = true,
      profile = cleanName
    })
    if not encoded then
      return false, encErr
    end

    local okWrite, writeErr = pcall(fs.writefile, self:getAutoloadPath(), encoded)
    if not okWrite or writeErr == false then
      return false, "Could not save Auto-Load settings."
    end

    self.autoInfo = { enabled = true, profile = cleanName }
    self:updateStatusDisplay()
    return true, "Auto-Load enabled for profile '" .. cleanName .. "'."
  end

  function ManagerProto:clearAutoloadConfig()
    if self.destroyed then return false, "Window has been closed." end
    local fs = getFsApi()
    local path = self:getAutoloadPath()
    local cleared = false
    if fs.canFolder and fs.canWrite and ensureGameFolder(fs, self.gameDir) then
      local encoded = safeJsonEncode({ enabled = false, profile = "" })
      if encoded then
        local ok, result = pcall(fs.writefile, path, encoded)
        cleared = ok and result ~= false
      end
    end
    if not cleared and fs.canDelete then
      local ok, result = pcall(fs.delfile, path)
      cleared = ok and result ~= false
    end
    if not cleared and fs.canRead then
      local ok, exists = pcall(fs.isfile, path)
      cleared = ok and exists == false
    end
    if not cleared then return false, "Could not disable Auto-Load." end
    self.autoInfo = { enabled = false, profile = "" }
    self:updateStatusDisplay()
    return true, "Auto-Load disabled."
  end

  function ManagerProto:loadAutoloadConfig(isAutoTrigger)
    if self.destroyed then
      return false, "Window has been closed."
    end
    if isAutoTrigger and self.autoloadAttempted then
      return false, "Auto-Load already executed."
    end
    self.autoloadAttempted = true

    local autoInfo = self:getAutoloadInfo()
    self.autoInfo = autoInfo
    if not autoInfo.enabled or autoInfo.profile == "" then
      return false, "No Auto-Load profile configured."
    end

    local ok, msg = self:loadConfig(autoInfo.profile)
    if self.destroyed then return false, "Window has been closed." end
    if ok then
      if isAutoTrigger then self:notify("Config Manager", "Auto-Loaded", msg, 3.5) end
      if self.uiRefs.savedDropdown and self.selectedDropdownProfile ~= autoInfo.profile then
        self:refreshConfigUI(autoInfo.profile)
      end
    else
      self:notify("Config Manager", "Auto-Load Failed", msg, 4)
    end
    return ok, msg
  end

  function ManagerProto:resetConfigDefaults()
    local ok, err, stats = self:applyValues({}, true)
    if not ok then return false, err end
    self.loadedProfile = "Defaults"
    self:updateStatusDisplay()
    return true, "Restored " .. stats.applied .. " setting(s) to default values."
  end

  function ManagerProto:exportConfigJson()
    local snapshot = self:buildSnapshot()
    return safeJsonEncode(snapshot)
  end

  function ManagerProto:importConfigJson(jsonText)
    local values, decErr = decodeSnapshot(jsonText, self.allowCrossPlace)
    if not values then return false, decErr end
    local okApply, applyErr, stats = self:applyValues(values)
    if not okApply then
      return false, applyErr
    end
    self.loadedProfile = "Imported JSON"
    self:updateStatusDisplay()
    local updated = stats and stats.applied or 0
    local synced = stats and stats.synced or 0
    return true, "Imported JSON config (" .. tostring(updated) .. " updated, " .. tostring(synced) .. " synced)."
  end

  function ManagerProto:getRegistry()
    local out = {}
    for _, rec in ipairs(self.registry) do
      table.insert(out, {
        key = rec.key,
        type = rec.type,
        controlRef = rec.controlRef,
        defaultValue = deepCopy(rec.defaultValue),
        multi = rec.multi,
        order = rec.order
      })
    end
    return out
  end

  -- Keep status rendering independent of file I/O during late control registration.
  function ManagerProto:readProfileList()
    local profiles = self:listConfigs()
    self.profileCount = #profiles
    self.autoInfo = self:getAutoloadInfo()
    return profiles
  end

  function ManagerProto:formatStatusText()
    local fs = getFsApi()
    local autoInfo = self.autoInfo
    local autoLabel = (autoInfo.enabled and autoInfo.profile ~= "")
      and ("Enabled (" .. autoInfo.profile .. ")")
      or "Disabled"
    local fsLabel = fs.supported and "Ready" or "Unavailable. Reset and JSON import are still available."

    return table.concat({
      "Game Folder: " .. tostring(self.gameFolder),
      "Loaded Profile: " .. tostring(self.loadedProfile or "None"),
      "Auto-Load: " .. autoLabel,
      "Saved Profiles: " .. tostring(self.profileCount) .. " | Tracked Controls: " .. tostring(#self.registry),
      "Storage: " .. fsLabel
    }, "\n")
  end

  function ManagerProto:updateStatusDisplay()
    if self.destroyed then
      return
    end
    local para = self.uiRefs.statusParagraph
    if para and type(para.Set) == "function" then
      pcall(para.Set, para, {
        Title = "Config Status",
        Content = self:formatStatusText()
      })
    end
  end

  function ManagerProto:refreshConfigUI(preferredSelection)
    if self.destroyed then
      return {}
    end
    local profiles = self:readProfileList()
    local target = preferredSelection or self.selectedDropdownProfile
    local selectedArr = {}
    if type(target) == "string" and target ~= "" and table.find(profiles, target) then
      selectedArr = { target }
      self.selectedDropdownProfile = target
    else
      self.selectedDropdownProfile = nil
    end

    local dd = self.uiRefs.savedDropdown
    if dd and type(dd.Refresh) == "function" then
      pcall(dd.Refresh, dd, profiles, selectedArr)
    end
    self:updateStatusDisplay()
    return profiles
  end

  function ManagerProto:mountConfigTab()
    if self.destroyed or self.configTabMounted then
      return
    end
    if type(self.isGuiAlive) == "function" and not self.isGuiAlive() then
      return
    end
    if type(self.getTabCount) == "function" and self.getTabCount() <= 0 then
      return
    end

    self.configTabMounted = true

    local configTab = self.createTabFn({
      Name = "Config",
      Icon = "save",
      IgnoreConfig = true,
      IsConfigTab = true
    })

    local profilesSection = configTab:AddSection("Config Profiles", true)
    local initialProfiles = self:readProfileList()
    local autoInfo = self.autoInfo
    if self.destroyed then return end
    local initialSelection = {}
    if autoInfo.enabled and table.find(initialProfiles, autoInfo.profile) then
      initialSelection = { autoInfo.profile }
      self.selectedDropdownProfile = autoInfo.profile
    end

    self.uiRefs.statusParagraph = profilesSection:AddParagraph({
      Title = "Config Status",
      Content = self:formatStatusText()
    })

    self.uiRefs.nameInput = profilesSection:AddInput({
      Title = "Config Name",
      Content = "Profile name used when saving a new configuration.",
      Default = self.configNameInput,
      PlaceholderText = "default",
      ClearTextOnFocus = false,
      IgnoreConfig = true,
      Callback = function(val)
        self.configNameInput = tostring(val or "")
      end
    })

    self.uiRefs.savedDropdown = profilesSection:AddDropdown({
      Title = "Saved Configs",
      Content = "Select a saved profile to load, overwrite, delete, or set as Auto-Load.",
      Multi = false,
      Options = initialProfiles,
      Default = initialSelection,
      IgnoreConfig = true,
      Callback = function(val)
        if type(val) == "table" and type(val[1]) == "string" and val[1] ~= "" then
          self.selectedDropdownProfile = val[1]
        elseif type(val) == "string" and val ~= "" then
          self.selectedDropdownProfile = val
        else
          self.selectedDropdownProfile = nil
        end
      end
    })

    profilesSection:AddButton({
      Title = "Save Config",
      Content = "Saves all current settings under the Config Name above.",
      Icon = GetIcon("save"),
      Callback = function()
        local rawName = (self.uiRefs.nameInput and type(self.uiRefs.nameInput.GetRawText) == "function")
          and self.uiRefs.nameInput:GetRawText()
          or self.configNameInput
        self.configNameInput = tostring(rawName or "")
        local ok, msg = self:saveConfig(self.configNameInput)
        self:notify("Config Manager", ok and "Saved" or "Save Failed", msg, 3.5)
      end
    })

    profilesSection:AddButton({
      Title = "Load Selected Config",
      Content = "Applies the settings from the selected profile.",
      Icon = GetIcon("download"),
      Callback = function()
        if not self.selectedDropdownProfile or self.selectedDropdownProfile == "" then
          self:notify("Config Manager", "No Profile Selected", "Select a profile in Saved Configs first.", 3)
          return
        end
        local ok, msg = self:loadConfig(self.selectedDropdownProfile)
        self:notify("Config Manager", ok and "Loaded" or "Load Failed", msg, 3.5)
      end
    })

    profilesSection:AddButton({
      Title = "Overwrite Selected Config",
      Content = "Overwrites the selected profile directly with your current settings.",
      Icon = GetIcon("file-cog"),
      Callback = function()
        if not self.selectedDropdownProfile or self.selectedDropdownProfile == "" then
          self:notify("Config Manager", "No Profile Selected", "Select a profile in Saved Configs to overwrite.", 3)
          return
        end
        local ok, msg = self:saveConfig(self.selectedDropdownProfile)
        self:notify("Config Manager", ok and "Overwritten" or "Overwrite Failed", msg, 3.5)
      end
    })

    profilesSection:AddButton({
      Title = "Delete Selected Config",
      Content = "Deletes the selected profile file and clears Auto-Load if linked.",
      Icon = GetIcon("trash"),
      Callback = function()
        if not self.selectedDropdownProfile or self.selectedDropdownProfile == "" then
          self:notify("Config Manager", "No Profile Selected", "Select a profile in Saved Configs to delete.", 3)
          return
        end
        local ok, msg = self:deleteConfig(self.selectedDropdownProfile)
        self:notify("Config Manager", ok and "Deleted" or "Delete Failed", msg, 3.5)
      end
    })

    profilesSection:AddButton({
      Title = "Refresh Config List",
      Content = "Rescans this game's config folder and updates the profile list.",
      Icon = GetIcon("refresh-cw"),
      Callback = function()
        local fs = getFsApi()
        local list = self:refreshConfigUI(self.selectedDropdownProfile)
        if not fs.supported then
          self:notify("Config Manager", "Storage Unavailable", "Profiles cannot be saved or listed on this device.", 4)
        else
          self:notify("Config Manager", "Refreshed", "Found " .. tostring(#list) .. " saved profile(s).", 2.5)
        end
      end
    })

    local backupSection = configTab:AddSection("Auto-Load & Backup", true)

    backupSection:AddButton({
      Title = "Set Selected as Auto-Load",
      Content = "Automatically loads the selected profile every time this script starts.",
      Icon = GetIcon("check"),
      Callback = function()
        if not self.selectedDropdownProfile or self.selectedDropdownProfile == "" then
          self:notify("Config Manager", "No Profile Selected", "Select a saved profile in Saved Configs first.", 3)
          return
        end
        local ok, msg = self:setAutoloadConfig(self.selectedDropdownProfile)
        self:notify("Config Manager", ok and "Auto-Load Set" or "Auto-Load Failed", msg, 3.5)
      end
    })

    backupSection:AddButton({
      Title = "Clear Auto-Load",
      Content = "Disables automatic config loading for this game.",
      Icon = GetIcon("sliders"),
      Callback = function()
        local ok, msg = self:clearAutoloadConfig()
        self:notify("Config Manager", ok and "Auto-Load Cleared" or "Action Failed", msg, 3)
      end
    })

    backupSection:AddButton({
      Title = "Reset All to Defaults",
      Content = "Restores every registered setting back to its initial default value.",
      Icon = GetIcon("rotate-ccw"),
      Callback = function()
        local ok, msg = self:resetConfigDefaults()
        self:notify("Config Manager", ok and "Defaults Restored" or "Reset Failed", msg, 3.5)
      end
    })

    backupSection:AddButton({
      Title = "Copy Config JSON",
      Content = "Copies the current configuration JSON to your clipboard for backup or sharing.",
      Icon = GetIcon("copy"),
      Callback = function()
        local fs = getFsApi()
        if not fs.canClipboard then
          self:notify("Config Manager", "Clipboard Unavailable", "Clipboard access is unavailable.", 3.5)
          return
        end
        local jsonStr, encErr = self:exportConfigJson()
        if not jsonStr then
          self:notify("Config Manager", "Export Failed", tostring(encErr), 3.5)
          return
        end
        local okClip, result = pcall(fs.setclipboard, jsonStr)
        if okClip and result ~= false then
          self:notify("Config Manager", "Copied JSON", "Current config JSON copied to clipboard (" .. tostring(#self.registry) .. " settings).", 3)
        else
          self:notify("Config Manager", "Clipboard Error", "Could not copy the configuration.", 3.5)
        end
      end
    })

    self.uiRefs.importInput = backupSection:AddInput({
      Title = "Import Config JSON",
      Content = "Paste a configuration JSON string here to import.",
      Default = "",
      PlaceholderText = "Paste JSON...",
      ClearTextOnFocus = false,
      IgnoreConfig = true,
      Callback = function(val)
        self.importJsonInput = tostring(val or "")
      end
    })

    backupSection:AddButton({
      Title = "Import & Apply JSON",
      Content = "Validates and applies the JSON configuration pasted above.",
      Icon = GetIcon("upload"),
      Callback = function()
        local rawJson = (self.uiRefs.importInput and type(self.uiRefs.importInput.GetRawText) == "function")
          and self.uiRefs.importInput:GetRawText()
          or self.importJsonInput
        self.importJsonInput = tostring(rawJson or "")
        local ok, msg = self:importConfigJson(self.importJsonInput)
        self:notify("Config Manager", ok and "Imported" or "Import Failed", msg, 4)
      end
    })

    if type(self.syncTabOrdersFn) == "function" then
      self.syncTabOrdersFn()
    end
  end

  -- Start on the first real tab, even if it is created long after the window.
  -- A single timer wakes at the next deadline. Continued registration postpones it.
  function ManagerProto:scheduleLifecycle()
    if self.destroyed or self.lifecycleRunning or not self.isGuiAlive() then return end
    if self.getTabCount() == 0 then return end
    local needsTab = self.autoConfigTab and not self.configTabMounted
    local needsLoad = not self.autoloadAttempted and (self.uiReady or not self.deferAutoload)
    if not needsTab and not needsLoad then return end

    local quietTime
    if self.uiReady then
      quietTime = 0.05
    elseif needsTab then
      quietTime = self.hasCreditsTab and 0.25 or 0.7
    else
      quietTime = self.hasCreditsTab and 0.35 or 4
    end
    local deadline = self.lastActivityClock + quietTime
    if self.lifecycleTimer then
      if self.nextWake <= deadline then return end
      task.cancel(self.lifecycleTimer)
    end
    self.nextWake = deadline
    self.lifecycleTimer = task.delay(math.max(0, deadline - os.clock()), function()
      self.lifecycleTimer = nil
      if self.destroyed or not self.isGuiAlive() or self.getTabCount() == 0 then return end
      if os.clock() < self.lastActivityClock + quietTime then
        self:scheduleLifecycle()
        return
      end
      if needsTab then
        self.lifecycleRunning = true
        local ok, err = pcall(self.mountConfigTab, self)
        self.lifecycleRunning = false
        if not ok then
          self.configTabMounted = true
          warn("[Dyntic UI] Config tab could not be initialized", err)
        end
        self:scheduleLifecycle()
      elseif needsLoad and not self.autoloadAttempted then
        local ok, err = pcall(self.loadAutoloadConfig, self, true)
        if not ok then warn("[Dyntic UI] Auto-Load failed", err) end
      end
    end)
  end

  function ManagerProto:destroy()
    if self.destroyed then return end
    self.destroyed = true
    if self.lifecycleTimer then
      task.cancel(self.lifecycleTimer)
      self.lifecycleTimer = nil
    end
    table.clear(self.registry)
    table.clear(self.registryByKey)
    table.clear(self.keyCounts)
    table.clear(self.uiRefs)
    self.createTabFn = nil
    self.notifyFn = nil
    self.syncTabOrdersFn = nil
  end

  function ConfigManagerModule.new(opts)
    local customFolder = opts and opts.configFolder
    local gameFolder = sanitizeFolderName(customFolder) or tostring(game.PlaceId)

    local self = setmetatable({
      windowTitle = tostring((opts and opts.windowTitle) or "Dyntic Hub"),
      gameFolder = gameFolder,
      gameDir = CONFIG_SUB_FOLDER .. "/" .. gameFolder,
      autoConfigTab = (opts == nil) or (opts.autoConfigTab ~= false),
      deferAutoload = opts.deferAutoload == true,
      allowCrossPlace = opts.allowCrossPlaceConfig == true,
      uiReady = false,
      isGuiAlive = opts.isGuiAlive,
      getTabCount = opts.getTabCount,
      createTabFn = opts.createTabFn,
      notifyFn = opts.notifyFn,
      syncTabOrdersFn = opts.syncTabOrdersFn,
      registry = {},
      registryByKey = {},
      keyCounts = {},
      uiRefs = {},
      loadedProfile = "None",
      profileCount = 0,
      autoInfo = { enabled = false, profile = "" },
      selectedDropdownProfile = nil,
      configNameInput = "default",
      importJsonInput = "",
      isLoadingConfig = false,
      configTabMounted = false,
      autoloadAttempted = false,
      hasCreditsTab = false,
      lastActivityClock = os.clock(),
      destroyed = false
    }, ManagerProto)

    return self
  end
end

local function bindCloseDialog(Main, Close, onConfirm)
  local ConfirmationOverlay = Custom:Create("Frame", {
    Name = "ConfirmationOverlay",
    BackgroundColor3 = Theme.Overlay,
    BackgroundTransparency = 1,
    BorderSizePixel = 0,
    Size = UDim2.new(1, 0, 1, 0),
    ZIndex = 999,
    Visible = false
  }, Main)
  Custom:Create("UICorner", { CornerRadius = UDim.new(0, 8) }, ConfirmationOverlay)

  local ConfirmationModal = Custom:Create("Frame", {
    Name = "ConfirmationModal",
    BackgroundColor3 = Theme.ModalBg,
    BackgroundTransparency = 0,
    Position = UDim2.new(0.5, 0, 0.5, 0),
    AnchorPoint = Vector2.new(0.5, 0.5),
    Size = UDim2.new(0, 264, 0, 118),
    ZIndex = 1000,
    ClipsDescendants = true
  }, ConfirmationOverlay)

  local ModalScale = Custom:Create("UIScale", {
    Scale = 0.92
  }, ConfirmationModal)

  Custom:Create("UICorner", { CornerRadius = UDim.new(0, 10) }, ConfirmationModal)
  Custom:Create("UIStroke", { Color = Theme.BorderHover, Thickness = 1, Transparency = 0.25 }, ConfirmationModal)

  Custom:Create("ImageLabel", {
    Name = "WarningIcon",
    BackgroundTransparency = 1,
    Image = "rbxassetid://10709753149",
    Size = UDim2.new(0, 24, 0, 24),
    Position = UDim2.new(0, 16, 0, 16),
    ZIndex = 1001,
    ImageColor3 = Theme.DangerIcon
  }, ConfirmationModal)

  Custom:Create("TextLabel", {
    Name = "ConfirmTitle",
    Font = Fonts.Bold,
    Text = "Close Dyntic Hub?",
    TextColor3 = Theme.TextPrimary,
    TextSize = 15,
    TextXAlignment = Enum.TextXAlignment.Left,
    BackgroundTransparency = 1,
    Size = UDim2.new(1, -64, 0, 18),
    Position = UDim2.new(0, 50, 0, 14),
    ZIndex = 1001,
  }, ConfirmationModal)

  Custom:Create("TextLabel", {
    Name = "ConfirmText",
    Font = Fonts.Medium,
    Text = "Unsaved settings will be lost.",
    TextColor3 = Theme.TextSecondary,
    TextSize = 13,
    TextXAlignment = Enum.TextXAlignment.Left,
    TextYAlignment = Enum.TextYAlignment.Top,
    BackgroundTransparency = 1,
    Size = UDim2.new(1, -64, 0, 30),
    Position = UDim2.new(0, 50, 0, 34),
    ZIndex = 1001,
    TextWrapped = true
  }, ConfirmationModal)

  local ButtonContainer = Custom:Create("Frame", {
    Name = "ButtonContainer",
    BackgroundTransparency = 1,
    Size = UDim2.new(1, -32, 0, 32),
    Position = UDim2.new(0, 16, 1, -46),
    ZIndex = 1001
  }, ConfirmationModal)

  local NoBtn = Custom:Create("TextButton", {
    Name = "NoBtn",
    Font = Fonts.Bold,
    Text = "Cancel",
    AutoButtonColor = false,
    TextColor3 = Theme.TextPrimary,
    TextSize = 13,
    BackgroundColor3 = Theme.SurfaceRaised,
    BorderSizePixel = 0,
    Size = UDim2.new(0.48, 0, 1, 0),
    Position = UDim2.new(0, 0, 0, 0),
    ZIndex = 1002
  }, ButtonContainer)
  Custom:Create("UICorner", { CornerRadius = UDim.new(0, 6) }, NoBtn)
  local noStroke = Custom:Create("UIStroke", { Color = Theme.BorderCard, Thickness = 1, Transparency = 0.2 }, NoBtn)
  NoBtn.MouseEnter:Connect(function()
    TweenService:Create(NoBtn, TweenInfo.new(0.14), { BackgroundColor3 = Theme.CardHover }):Play()
    TweenService:Create(noStroke, TweenInfo.new(0.14), { Color = Theme.BorderHover }):Play()
  end)
  NoBtn.MouseLeave:Connect(function()
    TweenService:Create(NoBtn, TweenInfo.new(0.14), { BackgroundColor3 = Theme.SurfaceRaised }):Play()
    TweenService:Create(noStroke, TweenInfo.new(0.14), { Color = Theme.BorderCard }):Play()
  end)

  local YesBtn = Custom:Create("TextButton", {
    Name = "YesBtn",
    Font = Fonts.Bold,
    Text = "Close UI",
    AutoButtonColor = false,
    TextColor3 = Theme.TextBright,
    TextSize = 13,
    BackgroundColor3 = Theme.DangerFill,
    BorderSizePixel = 0,
    Size = UDim2.new(0.48, 0, 1, 0),
    Position = UDim2.new(0.52, 0, 0, 0),
    ZIndex = 1002
  }, ButtonContainer)
  Custom:Create("UICorner", { CornerRadius = UDim.new(0, 6) }, YesBtn)
  YesBtn.MouseEnter:Connect(function()
    TweenService:Create(YesBtn, TweenInfo.new(0.14), { BackgroundColor3 = Theme.DangerHover }):Play()
  end)
  YesBtn.MouseLeave:Connect(function()
    TweenService:Create(YesBtn, TweenInfo.new(0.14), { BackgroundColor3 = Theme.DangerFill }):Play()
  end)

  local isModalClosing = false

  local function closeUIAndModal(destroyAfter)
    if not ConfirmationOverlay.Parent or not ConfirmationOverlay.Visible or isModalClosing then return end
    isModalClosing = true
    local info = TweenInfo.new(0.18, Enum.EasingStyle.Quint, Enum.EasingDirection.In)
    TweenService:Create(ModalScale, info, { Scale = 0.92 }):Play()
    local fade = TweenService:Create(ConfirmationOverlay, info, { BackgroundTransparency = 1 })
    fade.Completed:Once(function(state)
      if not ConfirmationOverlay.Parent then return end
      isModalClosing = false
      if state ~= Enum.PlaybackState.Completed then return end
      ConfirmationOverlay.Visible = false
      if destroyAfter then onConfirm() end
    end)
    fade:Play()
  end

  Close.Activated:Connect(function(input)
    CircleClick(Close, input)
    if isModalClosing then return end
    ModalScale.Scale = 0.92
    ConfirmationOverlay.Visible = true
    local tInfo = TweenInfo.new(0.22, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
    TweenService:Create(ConfirmationOverlay, TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { BackgroundTransparency = 0.45 }):Play()
    TweenService:Create(ModalScale, tInfo, { Scale = 1 }):Play()
  end)

  NoBtn.Activated:Connect(function(input)
    CircleClick(NoBtn, input)
    closeUIAndModal()
  end)

  YesBtn.Activated:Connect(function(input)
    if isModalClosing or not ConfirmationOverlay.Parent then return end
    CircleClick(YesBtn, input)
    closeUIAndModal(true)
  end)

  return ConfirmationOverlay, closeUIAndModal
end

-- One shortcut belongs to the window, even when several tabs contain settings.
local function createWindowShortcut(addButton, track)
  local key = Enum.KeyCode.RightControl
  local label, timeout
  local shortcut = {}

  local function description()
    local name = key.Name:gsub("(%l)(%u)", "%1 %2"):gsub("Control", "Ctrl")
    return "Press " .. name .. " to minimize or restore the window. Select to change."
  end

  local function resetPrompt()
    timeout = nil
    if label.Parent then label.Text = description() end
  end

  function shortcut.cancel()
    if not timeout then return end
    task.cancel(timeout)
    resetPrompt()
  end

  label = addButton({
    Title = "Window shortcut",
    Content = description(),
    Callback = function()
      if timeout then
        shortcut.cancel()
        return
      end
      label.Text = "Press a key within 8 seconds. Press Esc to cancel."
      timeout = task.delay(8, resetPrompt)
    end
  })

  track(UserInputService.WindowFocusReleased:Connect(shortcut.cancel))
  track(UserInputService.TextBoxFocused:Connect(shortcut.cancel))

  function shortcut.shouldToggle(input, processed)
    if input.UserInputType ~= Enum.UserInputType.Keyboard then return false end
    if input.KeyCode == Enum.KeyCode.Escape then
      shortcut.cancel()
      return false
    end
    if processed or input.KeyCode == Enum.KeyCode.Unknown or UserInputService:GetFocusedTextBox() then
      return false
    end
    if timeout then
      key = input.KeyCode
      shortcut.cancel()
      return false
    end
    return input.KeyCode == key
  end

  return shortcut
end

function Dyntic_Library:CreateWindow(Config)
  Config = type(Config) == "table" and Config or {}
  local Title = Config[1] or Config.Title or ""
  local Description = Config[2] or Config.Description or ""
  local TabWidth = Config[3] or Config["Tab Width"] or 120
  local requestedSize = Config[4] or Config.SizeUi

  if activeWindow then
    activeWindow:Destroy()
  end
  local provider = Config.Notifications
  if type(provider) == "table" and type(provider.Notify) == "function" then
    notifications = provider
  end
  local Tabs = {}
  local cfgMgr
  local destroyed = false
  local Open_Close = OpenClose()
  local windowShortcut, shortcutAdded
  local onDestroy = Config.OnDestroy
  local TargetParent = GetSafeGuiParent()
  if TargetParent:FindFirstChild("Dyntic_UI") then
      TargetParent:FindFirstChild("Dyntic_UI"):Destroy()
  end
  local DynticUiGui = Custom:Create("ScreenGui", {
    Name = "Dyntic_UI",
    AutoLocalize = false,
    ZIndexBehavior = Enum.ZIndexBehavior.Sibling
  }, TargetParent)

  local windowConnections = {}
  local function trackWindowConn(conn)
    table.insert(windowConnections, conn)
    return conn
  end

  local capturePointer = createPointerRouter(trackWindowConn)
  makeDraggable(Open_Close, Open_Close, capturePointer, true)
  local function measureWindow()
    local viewport = DynticUiGui.AbsoluteSize
    local camera = workspace.CurrentCamera
    if (viewport.X <= 0 or viewport.Y <= 0) and camera then viewport = camera.ViewportSize end
    return fitWindow(viewport, requestedSize, TabWidth)
  end
  local SizeUi, targetWindowScale = measureWindow()

  local DropShadowHolder = Custom:Create("Frame", {
    BackgroundTransparency = 1,
    BorderSizePixel = 0,
    Size = SizeUi,
    ZIndex = 0,
    Name = "DropShadowHolder",
    AnchorPoint = Vector2.new(0.5, 0.5),
    Position = UDim2.new(0.5, 0, 0.5, 0)
  }, DynticUiGui)
  local MainScale = Custom:Create("UIScale", {
    Scale = targetWindowScale * 0.94
  }, DropShadowHolder)

  local initTweenInfo = TweenInfo.new(0.26, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
  local initTween = TweenService:Create(MainScale, initTweenInfo, { Scale = targetWindowScale })

  local DropShadow = Custom:Create("ImageLabel", {
    Image = "",
    ImageColor3 = Theme.CanvasBottom,
    ImageTransparency = 0.5,
    ScaleType = Enum.ScaleType.Slice,
    SliceCenter = Rect.new(49, 49, 450, 450),
    AnchorPoint = Vector2.new(0.5, 0.5),
    BackgroundTransparency = 1,
    BorderSizePixel = 0,
    Position = UDim2.new(0.5, 0, 0.5, 0),
    Size = UDim2.fromScale(1, 1),
    ZIndex = 0,
    Name = "DropShadow"
  }, DropShadowHolder)

  local Main = Custom:Create("Frame", {
    AnchorPoint = Vector2.new(0.5, 0.5),
    BackgroundColor3 = Color3.fromRGB(255, 255, 255),
    BackgroundTransparency = 0.02,
    BorderSizePixel = 0,
    Position = UDim2.new(0.5, 0, 0.5, 0),
    Size = UDim2.fromScale(1, 1),
    Name = "Main"
  }, DropShadow)

  Custom:Create("UICorner", {
    CornerRadius = UDim.new(0, 8)
  }, Main)

  Custom:Create("UIGradient", {
    Rotation = 90,
    Color = ColorSequence.new({
      ColorSequenceKeypoint.new(0, Theme.CanvasTop),
      ColorSequenceKeypoint.new(1, Theme.CanvasBottom)
    })
  }, Main)

  Custom:Create("UIStroke", {
    Color = Theme.BorderCard,
    Thickness = 1,
    Transparency = 0.15
  }, Main)

  local Top = Custom:Create("Frame", {
    BackgroundTransparency = 1,
    BorderSizePixel = 0,
    Size = UDim2.new(1, 0, 0, 40),
    Name = "Top"
  }, Main)

  local TopLogo = Custom:Create("Frame", {
    AnchorPoint = Vector2.new(0, 0.5),
    Position = UDim2.new(0, 11, 0.5, 0),
    Size = UDim2.new(0, 22, 0, 22),
    BackgroundTransparency = 1,
    BorderSizePixel = 0,
    ClipsDescendants = true,
    Name = "TopLogo"
  }, Top)

  local TopLogoImg = Custom:Create("ImageLabel", {
    AnchorPoint = Vector2.new(0.5, 0.5),
    Position = UDim2.new(0.5, 0, 0.5, 0),
    BackgroundTransparency = 1,
    ScaleType = Enum.ScaleType.Fit,
    Name = "TopLogoImg"
  }, TopLogo)
  Custom:Create("UIAspectRatioConstraint", { AspectRatio = 1 }, TopLogoImg)
  Custom:Create("UICorner", { CornerRadius = UDim.new(0, 6) }, TopLogoImg)

  local topAsset, topCustom = ensureDynticUiLogo(function(loadedId)
    if TopLogoImg and TopLogoImg.Parent then
      TopLogoImg.Image = loadedId
      TopLogoImg.Size = UDim2.new(1, 0, 1, 0)
      TopLogoImg.ImageColor3 = Color3.fromRGB(255, 255, 255)
    end
  end)
  TopLogoImg.Image = topAsset
  if topCustom then
    TopLogoImg.Size = UDim2.new(1, 0, 1, 0)
    TopLogoImg.ImageColor3 = Color3.fromRGB(255, 255, 255)
  else
    TopLogoImg.Size = UDim2.new(0, 14, 0, 14)
    TopLogoImg.ImageColor3 = Theme.TextSecondary
  end

  local TextLabel = Custom:Create("TextLabel", {
    Font = Fonts.Bold,
    Text = Title,
    TextColor3 = Theme.TextPrimary,
    TextSize = 14,
    TextWrapped = false,
    TextTruncate = Enum.TextTruncate.AtEnd,
    TextXAlignment = Enum.TextXAlignment.Left,
    BackgroundTransparency = 1,
    BorderSizePixel = 0,
    Size = UDim2.new(1, -118, 1, 0),
    Position = UDim2.new(0, 40, 0, 0)
  }, Top)

  local titleTextWidth = TextLabel.TextBounds.X
  local okBounds, titleBounds = pcall(function()
    return TextService:GetTextSize(Title, 14, Fonts.Bold, Vector2.new(2000, 40))
  end)
  if okBounds and titleBounds then
    titleTextWidth = titleBounds.X
  end

  Custom:Create("TextLabel", {
    Font = Fonts.Medium,
    Text = Description,
    TextColor3 = Theme.TextSecondary,
    TextSize = 13,
    TextWrapped = false,
    TextTruncate = Enum.TextTruncate.AtEnd,
    TextXAlignment = Enum.TextXAlignment.Left,
    BackgroundTransparency = 1,
    BorderSizePixel = 0,
    Size = UDim2.new(1, -(titleTextWidth + 126), 1, 0),
    Position = UDim2.new(0, titleTextWidth + 46, 0, 0)
  }, Top)

  local Close = Custom:Create("TextButton", {
    Text = "",
    AutoButtonColor = false,
    AnchorPoint = Vector2.new(1, 0.5),
    BackgroundColor3 = Theme.DangerFill,
    BackgroundTransparency = 1,
    BorderSizePixel = 0,
    Position = UDim2.new(1, -8, 0.5, 0),
    Size = UDim2.new(0, 26, 0, 26),
    Name = "Close"
  }, Top)
  Custom:Create("UICorner", { CornerRadius = UDim.new(0, 6) }, Close)
  local CloseBtnIcon = Custom:Create("ImageLabel", {
    Image = "rbxassetid://10747384394",
    ImageColor3 = Theme.TextSecondary,
    AnchorPoint = Vector2.new(0.5, 0.5),
    Position = UDim2.new(0.5, 0, 0.5, 0),
    Size = UDim2.new(0, 13, 0, 13),
    BackgroundTransparency = 1,
  }, Close)
  Close.MouseEnter:Connect(function()
    TweenService:Create(Close, TweenInfo.new(0.14), { BackgroundTransparency = 0 }):Play()
    TweenService:Create(CloseBtnIcon, TweenInfo.new(0.14), { ImageColor3 = Theme.TextBright }):Play()
  end)
  Close.MouseLeave:Connect(function()
    TweenService:Create(Close, TweenInfo.new(0.14), { BackgroundTransparency = 1 }):Play()
    TweenService:Create(CloseBtnIcon, TweenInfo.new(0.14), { ImageColor3 = Theme.TextSecondary }):Play()
  end)

  local Min = Custom:Create("TextButton", {
    Text = "",
    AutoButtonColor = false,
    AnchorPoint = Vector2.new(1, 0.5),
    BackgroundColor3 = Theme.SurfaceRaised,
    BackgroundTransparency = 1,
    BorderSizePixel = 0,
    Position = UDim2.new(1, -38, 0.5, 0),
    Size = UDim2.new(0, 26, 0, 26),
    Name = "Min"
  }, Top)
  Custom:Create("UICorner", { CornerRadius = UDim.new(0, 6) }, Min)
  local MinBtnIcon = Custom:Create("ImageLabel", {
    Image = "rbxassetid://10734896206",
    ImageColor3 = Theme.TextSecondary,
    AnchorPoint = Vector2.new(0.5, 0.5),
    Position = UDim2.new(0.5, 0, 0.5, 0),
    Size = UDim2.new(0, 13, 0, 13),
    BackgroundTransparency = 1,
  }, Min)
  Min.MouseEnter:Connect(function()
    TweenService:Create(Min, TweenInfo.new(0.14), { BackgroundTransparency = 0.15 }):Play()
    TweenService:Create(MinBtnIcon, TweenInfo.new(0.14), { ImageColor3 = Theme.TextPrimary }):Play()
  end)
  Min.MouseLeave:Connect(function()
    TweenService:Create(Min, TweenInfo.new(0.14), { BackgroundTransparency = 1 }):Play()
    TweenService:Create(MinBtnIcon, TweenInfo.new(0.14), { ImageColor3 = Theme.TextSecondary }):Play()
  end)

  local LayersTab = Custom:Create("Frame", {
    BackgroundColor3 = Theme.SidebarBg,
    BackgroundTransparency = 0,
    BorderSizePixel = 0,
    Position = UDim2.new(0, 10, 0, 49),
    Size = UDim2.new(0, TabWidth, 1, -59),
    Name = "LayersTab"
  }, Main)

  Custom:Create("UICorner", {
    CornerRadius = UDim.new(0, 7)
  }, LayersTab)

  Custom:Create("UIStroke", {
    Color = Theme.BorderSubtle,
    Thickness = 1,
    Transparency = 0.25,
    ApplyStrokeMode = Enum.ApplyStrokeMode.Border
  }, LayersTab)

  Custom:Create("Frame", {
    AnchorPoint = Vector2.new(0.5, 0),
    BackgroundColor3 = Theme.BorderSubtle,
    BackgroundTransparency = 0,
    BorderSizePixel = 0,
    Position = UDim2.new(0.5, 0, 0, 40),
    Size = UDim2.new(1, 0, 0, 1),
    Name = "DecideFrame"
  }, Main)

  local Layers = Custom:Create("Frame", {
    BackgroundTransparency = 1,
    BorderSizePixel = 0,
    Position = UDim2.new(0, TabWidth + 20, 0, 49),
    Size = UDim2.new(1, -(TabWidth + 30), 1, -59),
    Name = "Layers"
  }, Main)

  local NameTab = Custom:Create("TextLabel", {
    Font = Fonts.Bold,
    Text = "",
    TextColor3 = Theme.TextPrimary,
    TextSize = 19,
    TextTruncate = Enum.TextTruncate.AtEnd,
    TextXAlignment = Enum.TextXAlignment.Left,
    BackgroundTransparency = 1,
    BorderSizePixel = 0,
    Size = UDim2.new(1, 0, 0, 26),
    Name = "NameTab"
  }, Layers)

  Custom:Create("Frame", {
    BackgroundColor3 = Theme.BorderSubtle,
    BackgroundTransparency = 0.25,
    BorderSizePixel = 0,
    Position = UDim2.new(0, 0, 0, 28),
    Size = UDim2.new(1, 0, 0, 1),
    Name = "ContentDivider"
  }, Layers)

  local LayersReal = Custom:Create("Frame", {
    AnchorPoint = Vector2.new(0, 1),
    BackgroundTransparency = 1,
    BorderSizePixel = 0,
    ClipsDescendants = true,
    Position = UDim2.new(0, 0, 1, 0),
    Size = UDim2.new(1, 0, 1, -34),
    Name = "LayersReal"
  }, Layers)

  local LayersFolder = Custom:Create("Folder", {
    Name = "LayersFolder"
  }, LayersReal)

  local ScrollTab = Custom:Create("ScrollingFrame", {
    CanvasSize = UDim2.new(0, 0, 0, 0),
    ScrollBarImageColor3 = Theme.BorderHover,
    ScrollBarImageTransparency = 0.65,
    ScrollBarThickness = 2,
    VerticalScrollBarInset = Enum.ScrollBarInset.ScrollBar,
    Active = true,
    BackgroundTransparency = 1,
    BorderSizePixel = 0,
    Position = UDim2.new(0, 4, 0, 4),
    Size = UDim2.new(1, -8, 1, -8),
    Name = "ScrollTab"
  }, LayersTab)

  Custom:Create("UIListLayout", {
    Padding = UDim.new(0, 3),
    SortOrder = Enum.SortOrder.LayoutOrder
  }, ScrollTab)

  local TabHeight = 33
  local CountTab = 0
  local CountDropdown = 0
  local activeTabOrder = 0
  local tabEntries = {}
  local activeChooseTween = nil
  local activeChooseFrame = nil
  local closeDropdownRef = nil
  local scheduleTabReflowRef = nil

  local function cancelTweens(list)
    if type(list) ~= "table" then
      return
    end
    for _, tw in ipairs(list) do
      if tw then
        pcall(function()
          tw:Cancel()
        end)
      end
    end
    table.clear(list)
  end

  local function removeFromList(list, value)
    if type(list) ~= "table" then
      return
    end
    local idx = table.find(list, value)
    if idx then
      table.remove(list, idx)
    end
  end

  local function selectTab(targetOrder, instant, skipReflow)
    local target = tabEntries[targetOrder]
    if not target then
      return
    end

    activeTabOrder = targetOrder
    NameTab.Text = target.name

    for order, entry in pairs(tabEntries) do
      local isSelected = (order == targetOrder)
      entry.page.Position = UDim2.new(0, 0, 0, 0)
      entry.page.Visible = isSelected

      cancelTweens(entry.tweens)
      local targetBg = isSelected and Theme.TabActiveBg or Theme.TabHoverBg
      local targetBgT = isSelected and 0.08 or 1
      local targetTextColor = isSelected and Theme.TextBright or Theme.TextTabIdle
      local targetIconColor = isSelected and Theme.AccentSoft or Theme.TextTabIdle

      if instant then
        entry.tab.BackgroundColor3 = targetBg
        entry.tab.BackgroundTransparency = targetBgT
        entry.nameLabel.TextColor3 = targetTextColor
        entry.iconLabel.ImageColor3 = targetIconColor
      else
        local tabInfo = TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
        local t1 = TweenService:Create(entry.tab, tabInfo, { BackgroundColor3 = targetBg, BackgroundTransparency = targetBgT })
        local t2 = TweenService:Create(entry.nameLabel, tabInfo, { TextColor3 = targetTextColor })
        local t3 = TweenService:Create(entry.iconLabel, tabInfo, { ImageColor3 = targetIconColor })
        entry.tweens = { t1, t2, t3 }
        t1:Play()
        t2:Play()
        t3:Play()
      end
    end

    if activeChooseFrame then
      if activeChooseTween then
        pcall(function()
          activeChooseTween:Cancel()
        end)
        activeChooseTween = nil
      end
      local chooseH = math.min(14, math.max(10, math.floor(TabHeight * 0.42)))
      local chooseOffsetY = math.floor((TabHeight - chooseH) / 2)
      local targetVisualIndex = (target.visualIndex ~= nil) and target.visualIndex or targetOrder
      local targetPos = UDim2.new(0, 2, 0, chooseOffsetY + (TabHeight + 3) * targetVisualIndex)
      local targetSize = UDim2.new(0, 3, 0, chooseH)

      if instant then
        activeChooseFrame.Position = targetPos
        activeChooseFrame.Size = targetSize
      else
        local tw = TweenService:Create(
          activeChooseFrame,
          TweenInfo.new(0.20, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
          { Position = targetPos, Size = targetSize }
        )
        activeChooseTween = tw
        tw:Play()
      end
    end

    if not skipReflow and scheduleTabReflowRef then
      scheduleTabReflowRef(targetOrder)
    end
  end

  local function UpdateSize()
    local totalHeight = 0
    local itemCount = 0

    for _, v in pairs(ScrollTab:GetChildren()) do
      if v:IsA("GuiObject") and v.Name ~= "UIListLayout" then
        totalHeight = totalHeight + v.Size.Y.Offset
        itemCount = itemCount + 1
      end
    end

    if itemCount > 1 then
      totalHeight = totalHeight + (itemCount - 1) * 3
    end

    ScrollTab.CanvasSize = UDim2.new(0, 0, 0, totalHeight)
  end

  local function RecalcTabHeight()
    if type(CountTab) ~= "number" or CountTab <= 0 then return end
    local currentScale = MainScale and MainScale.Scale or targetWindowScale
    if not DropShadowHolder.Visible or currentScale < (targetWindowScale * 0.96) then return end

    local available = math.floor((ScrollTab.AbsoluteSize.Y / currentScale) + 0.5)
    if not available or available <= 0 then return end

    local minimumHeight = UserInputService.TouchEnabled and 30 or 22
    TabHeight = math.clamp(math.floor((available - (CountTab - 1) * 3) / CountTab), minimumHeight, 33)

    local chooseH = math.min(14, math.max(10, math.floor(TabHeight * 0.42)))
    local chooseOffsetY = math.floor((TabHeight - chooseH) / 2)

    for _, child in pairs(ScrollTab:GetChildren()) do
      if child.Name == "Tab" then
        child.Size = UDim2.new(1, 0, 0, TabHeight)
      end
    end

    if activeChooseFrame then
      if activeChooseTween then
        pcall(function()
          activeChooseTween:Cancel()
        end)
        activeChooseTween = nil
      end
      local activeEntry = tabEntries[activeTabOrder]
      local activeVisualIndex = (activeEntry and activeEntry.visualIndex ~= nil) and activeEntry.visualIndex or activeTabOrder
      activeChooseFrame.Position = UDim2.new(0, 2, 0, chooseOffsetY + (TabHeight + 3) * activeVisualIndex)
      activeChooseFrame.Size = UDim2.new(0, 3, 0, chooseH)
    end

    UpdateSize()
  end

  local function syncTabLayoutOrders()
    local ordered = {}
    for _, entry in pairs(tabEntries) do
      if entry and entry.tab and entry.tab.Parent then
        table.insert(ordered, entry)
      end
    end
    table.sort(ordered, function(a, b)
      return (a.order or 0) < (b.order or 0)
    end)

    local regularTabs, configTabs, creditsTabs = {}, {}, {}
    for _, entry in ipairs(ordered) do
      if entry.order == 0 then
        table.insert(regularTabs, 1, entry)
      elseif entry.isConfigTab then
        table.insert(configTabs, entry)
      elseif entry.isCreditsTab then
        table.insert(creditsTabs, entry)
      else
        table.insert(regularTabs, entry)
      end
    end

    local visualIdx = 0
    local function assignGroup(group)
      for _, entry in ipairs(group) do
        entry.visualIndex = visualIdx
        if entry.tab and entry.tab.Parent then
          entry.tab.LayoutOrder = visualIdx
        end
        if entry.page and entry.page.Parent then
          entry.page.LayoutOrder = visualIdx
        end
        visualIdx += 1
      end
    end

    assignGroup(regularTabs)
    assignGroup(configTabs)
    assignGroup(creditsTabs)

    if activeChooseFrame then
      local activeEntry = tabEntries[activeTabOrder]
      local activeVisualIndex = (activeEntry and activeEntry.visualIndex ~= nil) and activeEntry.visualIndex or activeTabOrder
      local chooseH = math.min(14, math.max(10, math.floor(TabHeight * 0.42)))
      local chooseOffsetY = math.floor((TabHeight - chooseH) / 2)
      activeChooseFrame.Position = UDim2.new(0, 2, 0, chooseOffsetY + (TabHeight + 3) * activeVisualIndex)
      activeChooseFrame.Size = UDim2.new(0, 3, 0, chooseH)
    end

    RecalcTabHeight()
    UpdateSize()
  end

  local function getEstimatedCardWidth()
    local baseW = math.max(320, SizeUi.X.Offset)
    local layersW = math.max(160, baseW - (TabWidth + 30))
    return math.max(140, layersW - 10)
  end

  local isWindowOpen = true
  local isRestoringScroll = false
  local activeWindowTween = initTween
  local windowAnimConn = nil
  local windowAnimToken = 0
  local postOpenConn = nil
  local tabReflowConn = nil
  local viewportConn = nil
  local globalReflowQueued = false
  local trackedScrollFrames = {}
  local allCardItems = {}
  local allSections = {}
  local allDropdownOptions = {}

  local function getReadyScale()
    if destroyed or not DropShadowHolder.Parent or not DropShadowHolder.Visible then
      return nil
    end
    local currentScale = MainScale and MainScale.Scale or targetWindowScale
    if currentScale < (targetWindowScale * 0.96) then
      return nil
    end
    return currentScale
  end

  local function bindItemResize(itemFrame, titleLabel, contentLabel, opts)
    local lastValidWidth = 0
    local lastTitleText = titleLabel.Text or ""
    local lastContentText = contentLabel.Text or ""
    local titleLiveFloor = 0
    local contentLiveFloor = 0
    local titleLiveCap = nil
    local contentLiveCap = nil
    local pendingRefresh = false
    local checkLiveTextBounds = nil

    local itemRecord = {
      frame = itemFrame,
      tabOrder = opts.tabOrder,
      sectionRecord = opts.sectionRecord,
      dirty = true,
      refresh = nil
    }

    local wrappedOpts = {
      widthOffset = opts.widthOffset,
      minContentHeight = opts.minContentHeight,
      contentGap = opts.contentGap,
      minFrameHeight = opts.minFrameHeight,
      emptyFrameHeight = opts.emptyFrameHeight,
      hideWhenEmpty = opts.hideWhenEmpty,
      centerTitleWhenEmpty = opts.centerTitleWhenEmpty,
      topPadding = opts.topPadding,
      bottomPadding = opts.bottomPadding,
      onMeasuredWidth = function(w)
        if lastValidWidth > 10 and math.abs(w - lastValidWidth) > 1.5 then
          titleLiveFloor = 0
          contentLiveFloor = 0
          titleLiveCap = nil
          contentLiveCap = nil
        end
        lastValidWidth = w
      end
    }

    local function isItemVisibleForMeasure()
      if not itemFrame or not itemFrame.Parent or not itemFrame.Visible then
        return false
      end
      if not DropShadowHolder or not DropShadowHolder.Parent or not DropShadowHolder.Visible then
        return false
      end
      if opts.tabPage and not opts.tabPage.Visible then
        return false
      end
      return true
    end

    local function scheduleItemRefresh()
      if destroyed or not itemFrame.Parent or pendingRefresh then return end
      if not isItemVisibleForMeasure() then
        itemRecord.dirty = true
        if opts.sectionRecord then opts.sectionRecord.dirty = true end
        return
      end
      pendingRefresh = true
      task.defer(function()
        pendingRefresh = false
        if not destroyed and itemRecord.refresh then
          itemRecord.refresh(false, false)
        end
      end)
    end

    wrappedOpts.onAsyncReady = scheduleItemRefresh

    local function syncTextChangeState()
      local curTitle = titleLabel.Text or ""
      local curContent = contentLabel.Text or ""
      if curTitle ~= lastTitleText then
        lastTitleText = curTitle
        titleLiveFloor = 0
        titleLiveCap = nil
        itemRecord.dirty = true
      end
      if curContent ~= lastContentText then
        lastContentText = curContent
        contentLiveFloor = 0
        contentLiveCap = nil
        itemRecord.dirty = true
      end
    end

    local function apply(allowFallback, suppressSectionNotify)
      if not itemFrame or not itemFrame.Parent then
        return false
      end
      syncTextChangeState()

      if opts.beforeMeasure then
        opts.beforeMeasure()
      end

      wrappedOpts.extraHeight = opts.extraHeightFn and opts.extraHeightFn() or 0
      wrappedOpts.titleMinExtraY = titleLiveFloor
      wrappedOpts.contentMinExtraY = contentLiveFloor
      wrappedOpts.titleMaxLiveY = titleLiveCap
      wrappedOpts.contentMaxLiveY = contentLiveCap

      local readyScale = getReadyScale()
      local canLive = (readyScale ~= nil) and isItemVisibleForMeasure()

      if not canLive then
        itemRecord.dirty = true
        if opts.sectionRecord then
          opts.sectionRecord.dirty = true
        end
        if not allowFallback then
          return false
        end
        local fallbackW = lastValidWidth
        if fallbackW <= 10 then
          fallbackW = math.max(80, getEstimatedCardWidth() + (opts.widthOffset or -64))
        end
        wrappedOpts.uiScale = nil
        wrappedOpts.allowFallbackWidth = true
        wrappedOpts.fallbackWidth = fallbackW
        local changed = ResizeCardItem(itemFrame, titleLabel, contentLabel, wrappedOpts)
        if changed and not suppressSectionNotify and opts.onResized then
          opts.onResized(false, false)
        end
        return changed
      end

      wrappedOpts.uiScale = readyScale
      wrappedOpts.allowFallbackWidth = false
      wrappedOpts.fallbackWidth = lastValidWidth

      local changed, usedLiveWidth = ResizeCardItem(itemFrame, titleLabel, contentLabel, wrappedOpts)
      if usedLiveWidth then
        itemRecord.dirty = false
        if changed and not suppressSectionNotify and opts.onResized then
          opts.onResized(false, false)
        end
        if checkLiveTextBounds then
          task.defer(function()
            if itemFrame and itemFrame.Parent and isItemVisibleForMeasure() then
              checkLiveTextBounds(titleLabel, true)
              checkLiveTextBounds(contentLabel, false)
            end
          end)
        end
        return changed
      end

      itemRecord.dirty = true
      if opts.sectionRecord then
        opts.sectionRecord.dirty = true
      end
      return false
    end

    itemRecord.refresh = apply

    checkLiveTextBounds = function(label, isTitle)
      local scale = getReadyScale()
      if not scale or not isItemVisibleForMeasure() then
        return
      end
      if not label or not label.Parent or not label.Visible then
        return
      end
      local txt = label.Text or ""
      if txt == "" or label.AbsoluteSize.X <= 10 then
        return
      end
      local boundsY = label.TextBounds.Y / scale
      if boundsY <= 0 then
        return
      end
      local pad = isTitle and TITLE_HEIGHT_SAFETY_PAD or TEXT_HEIGHT_SAFETY_PAD
      local needed = math.ceil(boundsY) + pad
      local currentH = label.Size.Y.Offset
      local textSize = label.TextSize or (isTitle and 14 or 13)
      local explicitLines = CountExplicitLines(txt)
      local minValidH = ComputeAdjustedHeight(0, textSize, label.LineHeight or 1, explicitLines, pad)

      if (not label.TextFits) or (needed > currentH + 1) then
        if isTitle then
          titleLiveCap = nil
          if needed > titleLiveFloor then
            titleLiveFloor = needed
            scheduleItemRefresh()
          end
        else
          contentLiveCap = nil
          if needed > contentLiveFloor then
            contentLiveFloor = needed
            scheduleItemRefresh()
          end
        end
      elseif label.TextFits and needed >= minValidH and needed < (currentH - 2) then
        if isTitle then
          if titleLiveCap ~= needed then
            titleLiveFloor = 0
            titleLiveCap = needed
            scheduleItemRefresh()
          end
        else
          if contentLiveCap ~= needed then
            contentLiveFloor = 0
            contentLiveCap = needed
            scheduleItemRefresh()
          end
        end
      end
    end

    table.insert(allCardItems, itemRecord)
    local tabEntry = (opts.tabOrder ~= nil) and tabEntries[opts.tabOrder] or nil
    if tabEntry and tabEntry.items then
      table.insert(tabEntry.items, itemRecord)
    end
    if opts.sectionRecord and opts.sectionRecord.items then
      table.insert(opts.sectionRecord.items, itemRecord)
    end

    -- Perform safe initial sizing (uses estimated width if window is still opening, stays dirty until settled)
    apply(true, true)

    -- Height changes are produced by this layout pass. Only a width change
    -- requires another measurement.
    local lastWidth = titleLabel.AbsoluteSize.X
    titleLabel:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
      local width = titleLabel.AbsoluteSize.X
      if width == lastWidth then return end
      lastWidth = width
      scheduleItemRefresh()
    end)

    local function onTextChanged()
      syncTextChangeState()
      if opts.sectionRecord then opts.sectionRecord.dirty = true end
      scheduleItemRefresh()
    end
    titleLabel:GetPropertyChangedSignal("Text"):Connect(onTextChanged)
    contentLabel:GetPropertyChangedSignal("Text"):Connect(onTextChanged)

    titleLabel:GetPropertyChangedSignal("TextBounds"):Connect(function()
      checkLiveTextBounds(titleLabel, true)
    end)

    contentLabel:GetPropertyChangedSignal("TextBounds"):Connect(function()
      checkLiveTextBounds(contentLabel, false)
    end)

    itemFrame.Destroying:Connect(function()
      itemRecord.refresh = nil
      removeFromList(allCardItems, itemRecord)
      if tabEntry and tabEntry.items then
        removeFromList(tabEntry.items, itemRecord)
      end
      if opts.sectionRecord and opts.sectionRecord.items then
        removeFromList(opts.sectionRecord.items, itemRecord)
      end
    end)

    return function()
      apply(false, false)
    end
  end

  local function getMaxScroll(scrollFrame)
    return Vector2.new(
      math.max(0, scrollFrame.AbsoluteCanvasSize.X - scrollFrame.AbsoluteWindowSize.X),
      math.max(0, scrollFrame.AbsoluteCanvasSize.Y - scrollFrame.AbsoluteWindowSize.Y)
    )
  end

  local function captureScrollState(scrollFrame, entry)
    local currentScale = MainScale and MainScale.Scale or targetWindowScale
    if not scrollFrame.Visible or not isWindowOpen or isRestoringScroll or not DropShadowHolder.Visible or currentScale < (targetWindowScale * 0.98) then
      return
    end
    local pos = scrollFrame.CanvasPosition
    local maxScroll = getMaxScroll(scrollFrame)
    if currentScale ~= 1 and currentScale > 0 then
      pos = pos / currentScale
      maxScroll = maxScroll / currentScale
    end
    entry.pos = pos
    entry.maxScroll = maxScroll
  end

  local function snapshotAllScrollStates()
    for scrollFrame, entry in pairs(trackedScrollFrames) do
      if scrollFrame and scrollFrame.Parent and scrollFrame.Visible then
        captureScrollState(scrollFrame, entry)
      end
    end
  end

  local function refreshVisibleScrollFrames()
    for scrollFrame, entry in pairs(trackedScrollFrames) do
      if scrollFrame.Parent and scrollFrame.Visible and entry.refreshFn then
        entry.refreshFn()
      end
    end
  end

  local function markAllItemsDirty()
    for _, rec in ipairs(allCardItems) do
      rec.dirty = true
    end
    for _, sec in ipairs(allSections) do
      sec.dirty = true
    end
  end

  local function reflowTab(targetOrder, opts)
    local entry = tabEntries[targetOrder]
    if not entry or not entry.page or not entry.page.Parent then
      return
    end
    local force = opts and opts.force == true
    local preOpenFallback = opts and opts.preOpenFallback == true
    local instantSections = (opts == nil) or (opts.instantSections ~= false)

    local touchedSections = {}
    for _, itemRec in ipairs(entry.items) do
      if itemRec.frame and itemRec.frame.Parent then
        if force or itemRec.dirty then
          local changed = itemRec.refresh(preOpenFallback, true)
          if (changed or itemRec.dirty) and itemRec.sectionRecord then
            touchedSections[itemRec.sectionRecord] = true
          end
        end
      end
    end

    for _, secRec in ipairs(entry.sections) do
      if secRec.frame and secRec.frame.Parent then
        if force or secRec.dirty or touchedSections[secRec] then
          secRec.dirty = false
          if secRec.isOpen() then
            secRec.update(not instantSections, true)
          end
        end
      end
    end

    if entry.updateCanvas then
      entry.updateCanvas(false)
    end
  end

  local function reflowAllVisible(opts)
    if not DropShadowHolder or not DropShadowHolder.Parent or not DropShadowHolder.Visible then
      return
    end
    reflowTab(activeTabOrder, opts)
    for page, refreshers in pairs(allDropdownOptions) do
      if page.Parent and page.Visible then
        for _, refresh in pairs(refreshers) do refresh() end
      end
    end
    refreshVisibleScrollFrames()
  end

  local function stopPostOpenReflow()
    if postOpenConn then
      postOpenConn:Disconnect()
      postOpenConn = nil
    end
  end

  local function stopTabReflow()
    if tabReflowConn then
      tabReflowConn:Disconnect()
      tabReflowConn = nil
    end
  end

  local function scheduleTabReflow(targetOrder)
    stopTabReflow()
    if not isWindowOpen or not DropShadowHolder or not DropShadowHolder.Parent or not DropShadowHolder.Visible then
      return
    end
    if getReadyScale() then
      reflowTab(targetOrder, { force = false, instantSections = true })
    end
    local framesLeft = 2
    tabReflowConn = RunService.RenderStepped:Connect(function()
      if not DropShadowHolder or not DropShadowHolder.Parent or activeTabOrder ~= targetOrder then
        stopTabReflow()
        return
      end
      if not isWindowOpen or not DropShadowHolder.Visible then
        stopTabReflow()
        return
      end
      local scale = getReadyScale()
      if not scale then
        return
      end
      framesLeft -= 1
      reflowTab(targetOrder, { force = (framesLeft == 1), instantSections = true })
      if framesLeft <= 0 then
        stopTabReflow()
      end
    end)
  end

  scheduleTabReflowRef = scheduleTabReflow

  local function applyProportionalScroll()
    local wasRestoring = isRestoringScroll
    isRestoringScroll = true
    local currentScale = MainScale and MainScale.Scale or 1
    for scrollFrame, entry in pairs(trackedScrollFrames) do
      if scrollFrame and scrollFrame.Parent and scrollFrame.Visible then
        local savedPos = entry.pos
        if savedPos.X > 0 or savedPos.Y > 0 then
          local curMax = getMaxScroll(scrollFrame)
          local targetX = 0
          local targetY = 0
          if entry.maxScroll.X > 0 then
            targetX = (savedPos.X / entry.maxScroll.X) * curMax.X
          elseif savedPos.X > 0 and currentScale > 0 then
            targetX = savedPos.X * currentScale
          end
          if entry.maxScroll.Y > 0 then
            targetY = (savedPos.Y / entry.maxScroll.Y) * curMax.Y
          elseif savedPos.Y > 0 and currentScale > 0 then
            targetY = savedPos.Y * currentScale
          end
          scrollFrame.CanvasPosition = Vector2.new(
            math.clamp(targetX, 0, curMax.X),
            math.clamp(targetY, 0, curMax.Y)
          )
        end
      end
    end
    isRestoringScroll = wasRestoring
  end

  local function applyExactScroll()
    local wasRestoring = isRestoringScroll
    isRestoringScroll = true
    local currentScale = MainScale and MainScale.Scale or targetWindowScale
    for scrollFrame, entry in pairs(trackedScrollFrames) do
      if scrollFrame and scrollFrame.Parent and scrollFrame.Visible then
        local desiredPos = entry.pos
        if currentScale ~= 1 and currentScale > 0 then
          desiredPos = desiredPos * currentScale
        end
        local curMax = getMaxScroll(scrollFrame)
        local clamped = Vector2.new(
          math.clamp(desiredPos.X, 0, curMax.X),
          math.clamp(desiredPos.Y, 0, curMax.Y)
        )
        if scrollFrame.CanvasPosition ~= clamped then
          scrollFrame.CanvasPosition = clamped
        end
      end
    end
    isRestoringScroll = wasRestoring
  end

  local function stopWindowAnimTracking()
    if windowAnimConn then
      windowAnimConn:Disconnect()
      windowAnimConn = nil
    end
  end

  local function startWindowAnimTracking()
    stopWindowAnimTracking()
    windowAnimConn = RunService.RenderStepped:Connect(function()
      if not DropShadowHolder or not DropShadowHolder.Parent then
        stopWindowAnimTracking()
        return
      end
      if not DropShadowHolder.Visible then return end
      applyProportionalScroll()
    end)
  end

  local function registerScrollFrame(scrollFrame, refreshFn)
    local entry = {
      frame = scrollFrame,
      pos = scrollFrame.CanvasPosition,
      maxScroll = getMaxScroll(scrollFrame),
      refreshFn = refreshFn
    }
    trackedScrollFrames[scrollFrame] = entry

    scrollFrame:GetPropertyChangedSignal("CanvasPosition"):Connect(function()
      captureScrollState(scrollFrame, entry)
    end)

    scrollFrame.Destroying:Connect(function()
      trackedScrollFrames[scrollFrame] = nil
    end)
  end

  local function resetScrollState(scrollFrame)
    local entry = trackedScrollFrames[scrollFrame]
    if entry then
      entry.pos = Vector2.new(0, 0)
      entry.maxScroll = Vector2.new(0, 0)
    end
  end

  local function cleanupWindowConnections()
    if destroyed then return end
    destroyed = true
    if windowShortcut then windowShortcut.cancel() end
    windowAnimToken += 1
    if activeWindow == Tabs then
      table.clear(dynticUiLogoCallbacks)
      activeWindow = nil
      Dyntic_Library.Unloaded = true
      closeWindowNotices()
    end
    if Open_Close.Parent then Open_Close.Parent:Destroy() end
    if activeWindowTween then
      local tween = activeWindowTween
      activeWindowTween = nil
      tween:Cancel()
    end
    if activeChooseTween then activeChooseTween:Cancel() end
    for _, entry in pairs(tabEntries) do
      cancelTweens(entry.tweens)
    end
    if cfgMgr then
      cfgMgr:destroy()
    end
    stopWindowAnimTracking()
    stopPostOpenReflow()
    stopTabReflow()
    if viewportConn then
      pcall(function()
        viewportConn:Disconnect()
      end)
      viewportConn = nil
    end
    for _, conn in ipairs(windowConnections) do
      if conn and conn.Connected then
        pcall(function()
          conn:Disconnect()
        end)
      end
    end
    windowConnections = {}
    table.clear(allCardItems)
    table.clear(allSections)
    table.clear(allDropdownOptions)
    table.clear(trackedScrollFrames)
    table.clear(tabEntries)
    if type(onDestroy) == "function" then
      local ok, err = pcall(onDestroy)
      if not ok then warn("[Dyntic UI] Window cleanup failed", err) end
    end
  end

  function Tabs:Destroy()
    if destroyed then return end
    cleanupWindowConnections()
    DynticUiGui:Destroy()
  end
  DynticUiGui.Destroying:Connect(cleanupWindowConnections)

  local function updateViewport()
    if destroyed or globalReflowQueued then return end
    globalReflowQueued = true
    task.defer(function()
      globalReflowQueued = false
      if destroyed or not DynticUiGui.Parent then return end
      local size, scale = measureWindow()
      local resizing = size ~= SizeUi or scale ~= targetWindowScale
        or size.X.Scale ~= 0 or size.Y.Scale ~= 0
      local live = isWindowOpen and DropShadowHolder.Visible and not activeWindowTween
      if resizing and live then snapshotAllScrollStates() end
      SizeUi, targetWindowScale = size, scale
      if resizing then
        markAllItemsDirty()
        DropShadowHolder.Size = size
        if live then
          MainScale.Scale = scale
          RecalcTabHeight()
          reflowAllVisible({ force = true, instantSections = true })
          applyExactScroll()
        end
      end
      constrainPosition(DropShadowHolder, DropShadowHolder.Position)
      constrainPosition(Open_Close, Open_Close.Position)
    end)
  end

  local function bindCameraViewport()
    if destroyed then return end
    if viewportConn then viewportConn:Disconnect() end
    local camera = workspace.CurrentCamera
    viewportConn = camera and camera:GetPropertyChangedSignal("ViewportSize"):Connect(updateViewport)
    updateViewport()
  end
  bindCameraViewport()
  trackWindowConn(workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(bindCameraViewport))
  trackWindowConn(DynticUiGui:GetPropertyChangedSignal("AbsoluteSize"):Connect(updateViewport))

  ScrollTab.ChildAdded:Connect(UpdateSize)
  ScrollTab.ChildRemoved:Connect(UpdateSize)
  ScrollTab:GetPropertyChangedSignal("AbsoluteSize"):Connect(RecalcTabHeight)
  registerScrollFrame(ScrollTab, UpdateSize)
  initTween.Completed:Once(function(state)
    if destroyed then return end
    if activeWindowTween == initTween then
      activeWindowTween = nil
    end
    if state == Enum.PlaybackState.Completed and isWindowOpen and DropShadowHolder.Visible then
      MainScale.Scale = targetWindowScale
      constrainPosition(DropShadowHolder, DropShadowHolder.Position)
      RecalcTabHeight()
      reflowAllVisible({ force = true, instantSections = true })
      local initToken = windowAnimToken
      stopPostOpenReflow()
      local settleFrames = 2
      postOpenConn = RunService.RenderStepped:Connect(function()
        if not DropShadowHolder or not DropShadowHolder.Parent or windowAnimToken ~= initToken then
          stopPostOpenReflow()
          return
        end
        if not isWindowOpen or activeWindowTween ~= nil then
          stopPostOpenReflow()
          return
        end
        settleFrames -= 1
        RecalcTabHeight()
        reflowAllVisible({ force = (settleFrames == 1), instantSections = true })
        if settleFrames <= 0 then
          stopPostOpenReflow()
        end
      end)
    end
  end)

  local function closeWindow()
    if windowShortcut then windowShortcut.cancel() end
    if not isWindowOpen and not DropShadowHolder.Visible then return end
    windowAnimToken += 1
    local myToken = windowAnimToken
    stopPostOpenReflow()
    stopTabReflow()
    if closeDropdownRef then
      closeDropdownRef()
    end
    if isWindowOpen then
      snapshotAllScrollStates()
    end
    isWindowOpen = false
    isRestoringScroll = true
    if activeWindowTween then
      pcall(function()
        activeWindowTween:Cancel()
      end)
      activeWindowTween = nil
    end
    local tweenInfo = TweenInfo.new(0.18, Enum.EasingStyle.Quint, Enum.EasingDirection.In)
    local closeTween = TweenService:Create(MainScale, tweenInfo, { Scale = targetWindowScale * 0.94 })
    activeWindowTween = closeTween
    startWindowAnimTracking()
    closeTween:Play()
    closeTween.Completed:Once(function(state)
      if activeWindowTween ~= closeTween or windowAnimToken ~= myToken then return end
      activeWindowTween = nil
      stopWindowAnimTracking()
      if state ~= Enum.PlaybackState.Completed then return end
      DropShadowHolder.Visible = false
      isRestoringScroll = false
      if not Open_Close.Visible then Open_Close.Visible = true end
      constrainPosition(Open_Close, Open_Close.Position)
    end)
  end

  local function openWindow()
    if isWindowOpen and DropShadowHolder.Visible then return end
    windowAnimToken += 1
    local myToken = windowAnimToken
    stopPostOpenReflow()
    stopTabReflow()
    isWindowOpen = true
    isRestoringScroll = true
    if activeWindowTween then
      pcall(function()
        activeWindowTween:Cancel()
      end)
      activeWindowTween = nil
    end
    SizeUi, targetWindowScale = measureWindow()
    DropShadowHolder.Size = SizeUi
    MainScale.Scale = targetWindowScale * 0.94
    DropShadowHolder.Visible = true
    selectTab(activeTabOrder, true, true)
    reflowTab(activeTabOrder, { force = false, preOpenFallback = true, instantSections = true })
    local tweenInfo = TweenInfo.new(0.24, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
    local openTween = TweenService:Create(MainScale, tweenInfo, { Scale = targetWindowScale })
    activeWindowTween = openTween
    startWindowAnimTracking()
    openTween:Play()
    openTween.Completed:Once(function(state)
      if activeWindowTween ~= openTween or windowAnimToken ~= myToken then return end
      activeWindowTween = nil
      stopWindowAnimTracking()
      if state ~= Enum.PlaybackState.Completed then return end
      MainScale.Scale = targetWindowScale
      constrainPosition(DropShadowHolder, DropShadowHolder.Position)
      selectTab(activeTabOrder, true, true)
      RecalcTabHeight()
      reflowAllVisible({ force = true, instantSections = true })
      applyExactScroll()
      stopPostOpenReflow()
      local settleFrames = 2
      postOpenConn = RunService.RenderStepped:Connect(function()
        if not DropShadowHolder or not DropShadowHolder.Parent or windowAnimToken ~= myToken then
          stopPostOpenReflow()
          return
        end
        if not isWindowOpen or activeWindowTween ~= nil then
          stopPostOpenReflow()
          return
        end
        settleFrames -= 1
        RecalcTabHeight()
        reflowAllVisible({ force = (settleFrames == 1), instantSections = true })
        applyExactScroll()
        if settleFrames <= 0 then
          stopPostOpenReflow()
          isRestoringScroll = false
        end
      end)
    end)
    if Open_Close.Visible then Open_Close.Visible = false end
  end

  Min.Activated:Connect(function(input)
    CircleClick(Min, input)
    closeWindow()
  end)

  trackWindowConn(Open_Close.Activated:Connect(function()
    if Open_Close:GetAttribute("WasDragged") then
      Open_Close:SetAttribute("WasDragged", false)
      return
    end
    openWindow()
  end))

  local ConfirmationOverlay, closeUIAndModal = bindCloseDialog(Main, Close, function()
    Tabs:Destroy()
  end)
  makeDraggable(Top, DropShadowHolder, capturePointer, false)

  local MoreBlur = Custom:Create("Frame", {
    BackgroundColor3 = Theme.Overlay,
    BackgroundTransparency = 1,
    BorderSizePixel = 0,
    ClipsDescendants = true,
    Position = UDim2.new(0, 0, 0, 0),
    Size = UDim2.new(1, 0, 1, 0),
    Visible = false,
    Name = "MoreBlur",
    ZIndex = 20
  }, Main)

  Custom:Create("UICorner", { CornerRadius = UDim.new(0, 8) }, MoreBlur)

  local ConnectButton = Custom:Create("TextButton", {
    Text = "",
    AutoButtonColor = false,
    BackgroundTransparency = 1,
    BorderSizePixel = 0,
    Size = UDim2.new(1, 0, 1, 0),
    Name = "ConnectButton",
  }, MoreBlur)

  local activeDropdownStroke = nil
  local activeDropdownArrow = nil
  local isDropdownClosing = false

  local DropdownSelect = Custom:Create("Frame", {
    AnchorPoint = Vector2.new(1, 0.5),
    BackgroundColor3 = Theme.DropdownBg,
    BackgroundTransparency = 0,
    BorderSizePixel = 0,
    LayoutOrder = 1,
    Position = UDim2.new(1, 178, 0.5, 0),
    Size = UDim2.new(0, 168, 1, -18),
    Name = "DropdownSelect",
    ClipsDescendants = true,
  }, MoreBlur)

  local function closeDropdown()
    if not MoreBlur.Visible or isDropdownClosing then
      return
    end
    isDropdownClosing = true
    if activeDropdownStroke then
      TweenService:Create(activeDropdownStroke, TweenInfo.new(0.16, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Color = Theme.BorderInput, Transparency = 0.15 }):Play()
      activeDropdownStroke = nil
    end
    if activeDropdownArrow then
      TweenService:Create(activeDropdownArrow, TweenInfo.new(0.16, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Rotation = 0 }):Play()
      activeDropdownArrow = nil
    end
    local closeInfo = TweenInfo.new(0.18, Enum.EasingStyle.Quint, Enum.EasingDirection.In)
    TweenService:Create(MoreBlur, closeInfo, { BackgroundTransparency = 1 }):Play()
    local moveTween = TweenService:Create(DropdownSelect, closeInfo, { Position = UDim2.new(1, 178, 0.5, 0) })
    moveTween:Play()
    moveTween.Completed:Once(function()
      if not destroyed and isDropdownClosing then
        MoreBlur.Visible = false
        isDropdownClosing = false
      end
    end)
  end

  ConnectButton.Activated:Connect(closeDropdown)
  closeDropdownRef = closeDropdown

  trackWindowConn(UserInputService.InputBegan:Connect(function(input, gameProcessed)
    if destroyed then return end
    if windowShortcut then
      if ConfirmationOverlay.Visible or MoreBlur.Visible then
        windowShortcut.cancel()
      elseif windowShortcut.shouldToggle(input, gameProcessed) then
        Tabs:ToggleUI()
        return
      end
    end
    if gameProcessed then
      return
    end
    if input.KeyCode == Enum.KeyCode.Escape then
      if ConfirmationOverlay.Visible then
        closeUIAndModal()
      elseif MoreBlur.Visible then
        closeDropdown()
      end
    end
  end))

  Custom:Create("UICorner", {
    CornerRadius = UDim.new(0, 7),
    Parent = DropdownSelect
  })

  Custom:Create("UIStroke", {
    Color = Theme.BorderHover,
    Thickness = 1,
    Transparency = 0.25,
    ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
    Parent = DropdownSelect
  })

  local DropdownSelectReal = Custom:Create("Frame", {
    AnchorPoint = Vector2.new(0.5, 0.5),
    BackgroundTransparency = 1,
    BorderSizePixel = 0,
    ClipsDescendants = true,
    LayoutOrder = 1,
    Position = UDim2.new(0.5, 0, 0.5, 0),
    Size = UDim2.new(1, -12, 1, -12),
    Name = "DropdownSelectReal",
    Parent = DropdownSelect
  })

  local DropdownFolder = Custom:Create("Folder", {
    Name = "DropdownFolder",
    Parent = DropdownSelectReal
  })

  local dropdownPages = {}
  local function showDropdownPage(targetOrder)
    for order, page in pairs(dropdownPages) do
      if page and page.Parent then
        page.Position = UDim2.new(0, 0, 0, 0)
        page.Visible = (order == targetOrder)
      end
    end
    local activePage = dropdownPages[targetOrder]
    if activePage and activePage.Parent then
      task.defer(function()
        if not activePage or not activePage.Parent or not activePage.Visible then
          return
        end
        local refreshers = allDropdownOptions[activePage]
        if refreshers then
          for _, refresh in pairs(refreshers) do refresh() end
        end
        local scrollEntry = trackedScrollFrames[activePage]
        if scrollEntry and scrollEntry.refreshFn then
          scrollEntry.refreshFn()
        end
      end)
    end
  end

  -- Window-scoped configuration and tabs
  cfgMgr = ConfigManagerModule.new({
    windowTitle = Title,
    configFolder = Config.ConfigFolder,
    autoConfigTab = Config.AutoConfigTab,
    deferAutoload = Config.DeferAutoload,
    allowCrossPlaceConfig = Config.AllowCrossPlaceConfig,
    isGuiAlive = function()
      return DynticUiGui ~= nil and DynticUiGui.Parent ~= nil
    end,
    getTabCount = function()
      return CountTab
    end,
    createTabFn = function(tabConfig)
      return Tabs:CreateTab(tabConfig)
    end,
    notifyFn = function(nTitle, nDesc, nContent, nDelay)
      Dyntic_Library:SetNotification({
        Title = nTitle,
        Description = nDesc,
        Content = nContent,
        Delay = nDelay or 3.5
      })
    end,
    syncTabOrdersFn = syncTabLayoutOrders
  })

  function Tabs:CreateTab(Config)
    if destroyed then return nil end
    Config = type(Config) == "table" and Config or {}
    local _Name = Config[1] or Config.Name or ""
    local Icon = GetIcon(Config[2] or Config.Icon or "")
    local tabIgnoreConfig = (Config.IgnoreConfig == true)
    local isConfigTab = (Config.IsConfigTab == true)
    local isCreditsTab = (not isConfigTab) and (string.lower(ConfigManagerModule.trim(_Name)) == "credits")
    local tabOrder = CountTab

    local ScrolLayers = Custom:Create("ScrollingFrame", {
      ScrollBarImageColor3 = Theme.BorderHover,
      ScrollBarImageTransparency = 0.55,
      ScrollBarThickness = 2,
      VerticalScrollBarInset = Enum.ScrollBarInset.ScrollBar,
      Active = true,
      LayoutOrder = tabOrder,
      BackgroundTransparency = 1,
      BorderSizePixel = 0,
      Position = UDim2.new(0, 0, 0, 0),
      Size = UDim2.new(1, 0, 1, 0),
      Visible = (tabOrder == 0),
      Name = "ScrolLayers",
      Parent = LayersFolder
    })

    local ScrolListLayout = Custom:Create("UIListLayout", {
      Padding = UDim.new(0, 4),
      SortOrder = Enum.SortOrder.LayoutOrder,
      Parent = ScrolLayers
    })

    local ScrolPadding = Custom:Create("UIPadding", {
      PaddingLeft = UDim.new(0, 1),
      PaddingRight = UDim.new(0, 4),
      PaddingTop = UDim.new(0, 1),
      PaddingBottom = UDim.new(0, 4),
      Parent = ScrolLayers
    })

    local tabSections = {}
    local tabItems = {}
    local sectionByFrame = {}

    local function UpdateTabCanvasSize(useLiveLayout)
      if not ScrolLayers or not ScrolLayers.Parent then
        return
      end
      local padTop = ScrolPadding.PaddingTop.Offset
      local padBottom = ScrolPadding.PaddingBottom.Offset
      local listPad = ScrolListLayout.Padding.Offset

      local manualY = 0
      local visibleCount = 0
      local anyAnimating = false
      for _, child in ipairs(ScrolLayers:GetChildren()) do
        if child:IsA("GuiObject") and child.Visible then
          local secRec = sectionByFrame[child]
          local childH = child.Size.Y.Offset
          if secRec then
            childH = secRec.getTargetHeight()
            if secRec.isAnimating() then
              anyAnimating = true
            end
          end
          manualY += childH
          visibleCount += 1
        end
      end

      if visibleCount > 1 then
        manualY += (visibleCount - 1) * listPad
      end

      local contentY = manualY
      if useLiveLayout and not anyAnimating then
        local scale = getReadyScale()
        if scale and ScrolLayers.Visible then
          local absY = math.ceil(ScrolListLayout.AbsoluteContentSize.Y / scale)
          if absY > contentY then
            contentY = absY
          end
        end
      end

      local targetCanvasY = (visibleCount > 0) and (contentY + padTop + padBottom + 4) or 0
      if ScrolLayers.CanvasSize.Y.Offset ~= targetCanvasY then
        ScrolLayers.CanvasSize = UDim2.new(0, 0, 0, targetCanvasY)
      end
    end

    ScrolListLayout:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(function()
      UpdateTabCanvasSize(true)
    end)

    registerScrollFrame(ScrolLayers, function()
      UpdateTabCanvasSize(false)
    end)

    local Tab = Custom:Create("Frame", {
      BackgroundColor3 = tabOrder == 0 and Theme.TabActiveBg or Theme.TabHoverBg,
      BackgroundTransparency = tabOrder == 0 and 0.08 or 1,
      BorderSizePixel = 0,
      LayoutOrder = tabOrder,
      Size = UDim2.new(1, 0, 0, TabHeight),
      ZIndex = tabOrder == 0 and 2 or 1,
      Name = "Tab",
      Parent = ScrollTab
    })

    Custom:Create("UICorner", {
      CornerRadius = UDim.new(0, 6),
      Parent = Tab
    })

    local TabButton = Custom:Create("TextButton", {
      Text = "",
      AutoButtonColor = false,
      BackgroundTransparency = 1,
      BorderSizePixel = 0,
      Size = UDim2.new(1, 0, 1, 0),
      Name = "TabButton",
    }, Tab)

    local TabNameLabel = Custom:Create("TextLabel", {
      Font = Fonts.Bold,
      Text = _Name,
      TextColor3 = tabOrder == 0 and Theme.TextBright or Theme.TextTabIdle,
      TextSize = 14,
      TextTruncate = Enum.TextTruncate.AtEnd,
      TextXAlignment = Enum.TextXAlignment.Left,
      BackgroundTransparency = 1,
      BorderSizePixel = 0,
      Size = UDim2.new(1, -34, 1, 0),
      Position = UDim2.new(0, 30, 0, 0),
      Name = "TabName",
    }, Tab)

    local TabIconLabel = Custom:Create("ImageLabel", {
      Image = Icon,
      ImageColor3 = tabOrder == 0 and Theme.AccentSoft or Theme.TextTabIdle,
      AnchorPoint = Vector2.new(0, 0.5),
      BackgroundTransparency = 1,
      BorderSizePixel = 0,
      Position = UDim2.new(0, 9, 0.5, 0),
      Size = UDim2.new(0, 15, 0, 15),
      Name = "FeatureImg",
    }, Tab)

    if tabOrder == 0 then
      local initChooseH = math.min(14, math.max(10, math.floor(TabHeight * 0.42)))
      local ChooseFrame = Custom:Create("Frame", {
        BackgroundColor3 = Theme.Accent,
        BorderSizePixel = 0,
        Position = UDim2.new(0, 2, 0, math.floor((TabHeight - initChooseH) / 2)),
        Size = UDim2.new(0, 3, 0, initChooseH),
        ZIndex = 5,
        Name = "ChooseFrame",
      }, Tab)

      Custom:Create("UICorner", { CornerRadius = UDim.new(1, 0) }, ChooseFrame)
      activeChooseFrame = ChooseFrame
    end

    local tabEntry = {
      order = tabOrder,
      visualIndex = tabOrder,
      isConfigTab = isConfigTab,
      isCreditsTab = isCreditsTab,
      name = _Name,
      tab = Tab,
      page = ScrolLayers,
      nameLabel = TabNameLabel,
      iconLabel = TabIconLabel,
      tweens = {},
      items = tabItems,
      sections = tabSections,
      updateCanvas = UpdateTabCanvasSize
    }
    tabEntries[tabOrder] = tabEntry

    if tabOrder == 0 then
      selectTab(0, true, true)
    end

    TabButton.MouseEnter:Connect(function()
      if activeTabOrder ~= tabOrder then
        cancelTweens(tabEntry.tweens)
        local hoverInfo = TweenInfo.new(0.14)
        local t1 = TweenService:Create(Tab, hoverInfo, { BackgroundColor3 = Theme.TabHoverBg, BackgroundTransparency = 0.25 })
        local t2 = TweenService:Create(TabNameLabel, hoverInfo, { TextColor3 = Theme.TextTabHover })
        local t3 = TweenService:Create(TabIconLabel, hoverInfo, { ImageColor3 = Theme.TextTabHover })
        tabEntry.tweens = { t1, t2, t3 }
        t1:Play()
        t2:Play()
        t3:Play()
      end
    end)

    TabButton.MouseLeave:Connect(function()
      if activeTabOrder ~= tabOrder then
        cancelTweens(tabEntry.tweens)
        local leaveInfo = TweenInfo.new(0.14)
        local t1 = TweenService:Create(Tab, leaveInfo, { BackgroundTransparency = 1 })
        local t2 = TweenService:Create(TabNameLabel, leaveInfo, { TextColor3 = Theme.TextTabIdle })
        local t3 = TweenService:Create(TabIconLabel, leaveInfo, { ImageColor3 = Theme.TextTabIdle })
        tabEntry.tweens = { t1, t2, t3 }
        t1:Play()
        t2:Play()
        t3:Play()
      end
    end)

    TabButton.Activated:Connect(function(input)
      CircleClick(TabButton, input)
      selectTab(tabOrder, false)
    end)

    --- /// Section

    local Sections, CountSection = {}, 0

    function Sections:AddSection(Title, OpenSection, SectionOpts)
      if destroyed then return nil end
      Title = Title or ""
      local sectionTitle = Title
      OpenSection = OpenSection or false
      local sectionIgnoreConfig = tabIgnoreConfig or (type(SectionOpts) == "table" and SectionOpts.IgnoreConfig == true)

      if cfgMgr and not sectionIgnoreConfig then
        cfgMgr:noteActivity(false)
      end

      local Section = Custom:Create("Frame", {
        BackgroundColor3 = Color3.fromRGB(18, 18, 18),
        BackgroundTransparency = 0.999,
        BorderColor3 = Color3.fromRGB(30, 30, 30),
        BorderSizePixel = 0,
        ClipsDescendants = true,
        LayoutOrder = CountSection,
        Size = UDim2.new(1, 0, 0, 30),
        Name = "Section"
      }, ScrolLayers)

      local SectionReal = Custom:Create("Frame", {
        AnchorPoint = Vector2.new(0.5, 0),
        LayoutOrder = 1,
        Position = UDim2.new(0.5, 0, 0, 0),
        Size = UDim2.new(1, 0, 0, 30),
        Name = "SectionReal"
      }, Section)

      local sectionStroke = Custom:ApplyCardStyle(SectionReal, 6)

      local SectionButton = Custom:Create("TextButton", {
        Text = "",
        AutoButtonColor = false,
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        Size = UDim2.new(1, 0, 1, 0),
        Name = "SectionButton"
      }, SectionReal)
      Custom:BindCardHover(SectionButton, SectionReal, sectionStroke)

      local FeatureFrame = Custom:Create("Frame", {
        AnchorPoint = Vector2.new(1, 0.5),
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        Position = UDim2.new(1, -8, 0.5, 0),
        Size = UDim2.new(0, 18, 0, 18),
        Name = "FeatureFrame"
      }, SectionReal)

      Custom:Create("ImageLabel", {
        Image = "rbxassetid://10709791437",
        ImageColor3 = Theme.TextSecondary,
        AnchorPoint = Vector2.new(0.5, 0.5),
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        Position = UDim2.new(0.5, 0, 0.5, 0),
        Rotation = 0,
        Size = UDim2.new(0, 14, 0, 14),
        Name = "FeatureImg"
      }, FeatureFrame)

      Custom:Create("TextLabel", {
        Font = Fonts.Bold,
        Text = Title,
        TextColor3 = Theme.TextPrimary,
        TextSize = 14,
        TextWrapped = true,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextYAlignment = Enum.TextYAlignment.Center,
        AnchorPoint = Vector2.new(0, 0.5),
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        Position = UDim2.new(0, 10, 0.5, 0),
        Size = UDim2.new(1, -38, 1, -4),
        Name = "SectionTitle"
      }, SectionReal)

      local SectionDecideFrame = Custom:Create("Frame", {
        BackgroundColor3 = Color3.fromRGB(255, 255, 255),
        BorderSizePixel = 0,
        AnchorPoint = Vector2.new(0.5, 0),
        Position = UDim2.new(0.5, 0, 0, 33),
        Size = UDim2.new(0, 0, 0, 1),
        Name = "SectionDecideFrame"
      }, Section)
      Custom:Create("UICorner", { CornerRadius = UDim.new(1, 0) }, SectionDecideFrame)
      Custom:Create("UIGradient", {
        Color = ColorSequence.new{
          ColorSequenceKeypoint.new(0, Theme.BorderSubtle),
          ColorSequenceKeypoint.new(0.5, Theme.Accent),
          ColorSequenceKeypoint.new(1, Theme.BorderSubtle)
        }
      }, SectionDecideFrame)

      local SectionAdd = Custom:Create("Frame", {
        AnchorPoint = Vector2.new(0.5, 0),
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        ClipsDescendants = true,
        LayoutOrder = 1,
        Position = UDim2.new(0.5, 0, 0, 38),
        Size = UDim2.new(1, 0, 0, 0),
        Name = "SectionAdd"
      }, Section)

      Custom:Create("UICorner", {
        CornerRadius = UDim.new(0, 2)
      }, SectionAdd)

      local SectionListLayout = Custom:Create("UIListLayout", {
        Padding = UDim.new(0, 4),
        SortOrder = Enum.SortOrder.LayoutOrder
      }, SectionAdd)

      local SectionPadding = Custom:Create("UIPadding", {
        PaddingLeft = UDim.new(0, 1),
        PaddingRight = UDim.new(0, 1),
        PaddingTop = UDim.new(0, 1),
        PaddingBottom = UDim.new(0, 2),
      }, SectionAdd)

      local activeSectionTweens = {}
      local sectionTargetHeight = 30
      local sectionUpdateQueued = false
      local sectionAnimCount = 0
      local sectionAnimating = false
      local sectionRecord = nil

      local function computeSectionAddHeight(useLiveLayout)
        local padTop = SectionPadding.PaddingTop.Offset
        local padBottom = SectionPadding.PaddingBottom.Offset
        local listPad = SectionListLayout.Padding.Offset
        local manualY = 0
        local visibleCount = 0

        for _, v in ipairs(SectionAdd:GetChildren()) do
          if v:IsA("GuiObject") and v.Visible then
            manualY += v.Size.Y.Offset
            visibleCount += 1
          end
        end

        if visibleCount == 0 then
          return 0
        end

        if visibleCount > 1 then
          manualY += (visibleCount - 1) * listPad
        end

        local contentY = manualY
        if useLiveLayout then
          local scale = getReadyScale()
          if scale and ScrolLayers.Visible and OpenSection then
            local absY = math.ceil(SectionListLayout.AbsoluteContentSize.Y / scale)
            if absY > contentY then
              contentY = absY
            end
          end
        end

        return contentY + padTop + padBottom + 2
      end

      local function applySectionSize(animate, useLiveLayout)
        if not Section or not Section.Parent then
          return
        end
        cancelTweens(activeSectionTweens)
        sectionAnimating = false

        if not OpenSection then
          sectionTargetHeight = 30
          if animate then
            sectionAnimating = true
            local secTween = TweenInfo.new(0.16, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
            local t1 = TweenService:Create(FeatureFrame, secTween, { Rotation = 0 })
            local t2 = TweenService:Create(Section, secTween, { Size = UDim2.new(1, 0, 0, 30) })
            local t3 = TweenService:Create(SectionAdd, secTween, { Size = UDim2.new(1, 0, 0, 0) })
            local t4 = TweenService:Create(SectionDecideFrame, secTween, { Size = UDim2.new(0, 0, 0, 1) })
            activeSectionTweens = { t1, t2, t3, t4 }
            sectionAnimCount += 1
            local myAnim = sectionAnimCount
            t2.Completed:Once(function()
              if not destroyed and sectionAnimCount == myAnim then
                table.clear(activeSectionTweens)
                sectionAnimating = false
                UpdateTabCanvasSize(false)
              end
            end)
            t1:Play()
            t2:Play()
            t3:Play()
            t4:Play()
          else
            FeatureFrame.Rotation = 0
            Section.Size = UDim2.new(1, 0, 0, 30)
            SectionAdd.Size = UDim2.new(1, 0, 0, 0)
            SectionDecideFrame.Size = UDim2.new(0, 0, 0, 1)
          end
          UpdateTabCanvasSize(false)
          return
        end

        local addH = computeSectionAddHeight(useLiveLayout)
        local totalH = 38 + addH
        sectionTargetHeight = totalH

        if animate then
          sectionAnimating = true
          local secTween = TweenInfo.new(0.16, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
          local t1 = TweenService:Create(FeatureFrame, secTween, { Rotation = 90 })
          local t2 = TweenService:Create(Section, secTween, { Size = UDim2.new(1, 0, 0, totalH) })
          local t3 = TweenService:Create(SectionAdd, secTween, { Size = UDim2.new(1, 0, 0, addH) })
          local t4 = TweenService:Create(SectionDecideFrame, secTween, { Size = UDim2.new(1, 0, 0, 1) })
          activeSectionTweens = { t1, t2, t3, t4 }
          sectionAnimCount += 1
          local myAnim = sectionAnimCount
          t2.Completed:Once(function(state)
            if not destroyed and sectionAnimCount == myAnim then
              table.clear(activeSectionTweens)
              sectionAnimating = false
              local hadPendingDirty = sectionRecord and sectionRecord.dirty == true
              if hadPendingDirty then
                sectionRecord.dirty = false
              end
              if OpenSection and Section and Section.Parent and (state == Enum.PlaybackState.Completed or hadPendingDirty) then
                local settledH = computeSectionAddHeight(true)
                if SectionAdd.Size.Y.Offset ~= settledH or Section.Size.Y.Offset ~= (38 + settledH) then
                  sectionTargetHeight = 38 + settledH
                  Section.Size = UDim2.new(1, 0, 0, sectionTargetHeight)
                  SectionAdd.Size = UDim2.new(1, 0, 0, settledH)
                end
              end
              UpdateTabCanvasSize(false)
            end
          end)
          t1:Play()
          t2:Play()
          t3:Play()
          t4:Play()
        else
          FeatureFrame.Rotation = 90
          Section.Size = UDim2.new(1, 0, 0, totalH)
          SectionAdd.Size = UDim2.new(1, 0, 0, addH)
          SectionDecideFrame.Size = UDim2.new(1, 0, 0, 1)
        end

        UpdateTabCanvasSize(false)
      end

      local function UpdateSizeSection(animate, immediate)
        if not OpenSection and not animate then
          return
        end
        if animate or immediate then
          sectionUpdateQueued = false
          applySectionSize(animate == true, false)
          return
        end
        if sectionAnimating then
          if sectionRecord then
            sectionRecord.dirty = true
          end
          return
        end
        if sectionUpdateQueued then
          return
        end
        sectionUpdateQueued = true
        task.defer(function()
          sectionUpdateQueued = false
          if OpenSection and not sectionAnimating and Section and Section.Parent then
            applySectionSize(false, false)
          end
        end)
      end

      sectionRecord = {
        tabOrder = tabOrder,
        frame = Section,
        contentFrame = SectionAdd,
        items = {},
        dirty = true,
        isOpen = function()
          return OpenSection
        end,
        isAnimating = function()
          return sectionAnimating
        end,
        getTargetHeight = function()
          return sectionTargetHeight
        end,
        update = UpdateSizeSection
      }
      table.insert(allSections, sectionRecord)
      table.insert(tabSections, sectionRecord)
      sectionByFrame[Section] = sectionRecord

      Section.Destroying:Connect(function()
        sectionAnimCount += 1
        cancelTweens(activeSectionTweens)
        sectionByFrame[Section] = nil
        removeFromList(allSections, sectionRecord)
        removeFromList(tabSections, sectionRecord)
      end)

      local function ToggleSection(input)
        CircleClick(SectionButton, input)
        if OpenSection then
          OpenSection = false
          applySectionSize(true, false)
        else
          OpenSection = true
          for _, itemRec in ipairs(sectionRecord.items) do
            if itemRec.frame and itemRec.frame.Parent then
              itemRec.refresh(false, true)
            end
          end
          applySectionSize(true, false)
        end
      end

      SectionButton.Activated:Connect(ToggleSection)
      SectionAdd.ChildAdded:Connect(function()
        UpdateSizeSection(false, false)
      end)
      SectionAdd.ChildRemoved:Connect(function()
        UpdateSizeSection(false, false)
      end)
      SectionListLayout:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(function()
        if OpenSection and not sectionAnimating and getReadyScale() and ScrolLayers.Visible then
          local liveAddH = computeSectionAddHeight(true)
          if liveAddH ~= SectionAdd.Size.Y.Offset then
            sectionTargetHeight = 38 + liveAddH
            Section.Size = UDim2.new(1, 0, 0, sectionTargetHeight)
            SectionAdd.Size = UDim2.new(1, 0, 0, liveAddH)
            UpdateTabCanvasSize(false)
          end
        end
      end)

      applySectionSize(false, false)

      local Item, ItemCount = {}, 0
      -- Registration is shared by direct controls and FuncsV3 wrappers.
      local function registerSetting(config, title, kind, control, defaultValue)
        if sectionIgnoreConfig or config.IgnoreConfig == true then return end
        cfgMgr:noteActivity(false)
        cfgMgr:registerControl({
          tabName = _Name,
          sectionName = sectionTitle,
          title = title,
          flag = config.Flag,
          controlType = kind,
          controlRef = control,
          defaultValue = defaultValue,
          multi = control.Multi == true
        })
      end

      function Item:AddParagraph(Config)
        local Title = Config[1] or Config.Title or ""
        local Content = Config[2] or Config.Content or ""
        local SettingFuncs = {}

        local Paragraph = Custom:Create("Frame", {
          LayoutOrder = ItemCount,
          Size = UDim2.new(1, 0, 0, 50),
          Name = "Paragraph",
        }, SectionAdd)

        Custom:ApplyCardStyle(Paragraph, 6)

        local ParagraphTitle = Custom:Create("TextLabel", {
          Font = Fonts.Bold,
          Text = Title,
          TextColor3 = Theme.TextPrimary,
          TextSize = 14,
          LineHeight = 1.05,
          TextWrapped = true,
          TextXAlignment = Enum.TextXAlignment.Left,
          TextYAlignment = Enum.TextYAlignment.Top,
          BackgroundTransparency = 1,
          BorderSizePixel = 0,
          Position = UDim2.new(0, 10, 0, CARD_PAD_TOP),
          Size = UDim2.new(1, -20, 0, 16),
          Name = "ParagraphTitle",
        }, Paragraph)

        local ParagraphContent = Custom:Create("TextLabel", {
          Font = Fonts.Medium,
          Text = Content,
          TextColor3 = Theme.TextSecondary,
          TextSize = 13,
          LineHeight = 1.08,
          TextTransparency = 0,
          TextWrapped = true,
          TextXAlignment = Enum.TextXAlignment.Left,
          TextYAlignment = Enum.TextYAlignment.Top,
          BackgroundTransparency = 1,
          BorderSizePixel = 0,
          Position = UDim2.new(0, 10, 0, 27),
          Size = UDim2.new(1, -20, 0, 17),
          Name = "ParagraphContent",
        }, Paragraph)

        bindItemResize(Paragraph, ParagraphTitle, ParagraphContent, {
          widthOffset = -20,
          minContentHeight = 14,
          contentGap = 2,
          hideWhenEmpty = true,
          emptyFrameHeight = 34,
          minFrameHeight = 40,
          tabOrder = tabOrder,
          tabPage = ScrolLayers,
          sectionRecord = sectionRecord,
          onResized = UpdateSizeSection
        })

        function SettingFuncs:Set(NewConfig)
          if type(NewConfig) ~= "table" or not Paragraph.Parent then return end
          local newTitle = NewConfig[1]
          if newTitle == nil then newTitle = NewConfig.Title end
          local newContent = NewConfig[2]
          if newContent == nil then newContent = NewConfig.Content end
          if newTitle ~= nil and tostring(newTitle) ~= ParagraphTitle.Text then
            ParagraphTitle.Text = tostring(newTitle)
          end
          if newContent ~= nil and tostring(newContent) ~= ParagraphContent.Text then
            ParagraphContent.Text = tostring(newContent)
          end
        end

        ItemCount += 1
        if cfgMgr and not (tabIgnoreConfig or sectionIgnoreConfig) then
          cfgMgr:noteActivity(false)
        end
        return SettingFuncs
      end

      function Item:AddSeperator(Config)
        local Title = Config[1] or Config.Title or ""
        local Sep_Funcs = {}

        local Seperator = Custom:Create("Frame", {
          BackgroundColor3 = Theme.CardPress,
          BackgroundTransparency = 0,
          BorderSizePixel = 0,
          LayoutOrder = ItemCount,
          Size = UDim2.new(1, 0, 0, 28),
          Name = "Seperator",
        }, SectionAdd)

        local SeperatorTitle = Custom:Create("TextLabel", {
          Font = Fonts.Bold,
          Text = Title,
          TextColor3 = Theme.TextTabHover,
          TextSize = 13,
          TextXAlignment = Enum.TextXAlignment.Left,
          TextYAlignment = Enum.TextYAlignment.Center,
          BackgroundTransparency = 1,
          BorderSizePixel = 0,
          Position = UDim2.new(0, 10, 0, 0),
          Size = UDim2.new(1, -16, 1, 0),
          Name = "SeperatorTitle",
        }, Seperator)

        Custom:Create("UICorner", {
          CornerRadius = UDim.new(0, 6),
        }, Seperator)

        Custom:Create("UIStroke", {
          Color = Theme.BorderSubtle,
          Thickness = 1,
          Transparency = 0.2,
          ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
        }, Seperator)

        function Sep_Funcs:Set(Config)
          if destroyed then return end
          local Title = Config[1] or Config.Title or ""

          SeperatorTitle.Text = Title
        end

        ItemCount += 1
        return Sep_Funcs
      end

      function Item:AddLine()
        local LineFuncs = {}

        local Line = Custom:Create("Frame", {
          BackgroundColor3 = Theme.BorderSubtle,
          BackgroundTransparency = 0.15,
          BorderSizePixel = 0,
          LayoutOrder = ItemCount,
          Size = UDim2.new(1, 0, 0, 1),
          Name = "Line",
        }, SectionAdd)

        Custom:Create("UICorner", { CornerRadius = UDim.new(1, 0) }, Line)

        Custom:Create("UIGradient", {
          Color = ColorSequence.new{
            ColorSequenceKeypoint.new(0, Theme.CanvasBottom),
            ColorSequenceKeypoint.new(0.5, Theme.BorderHover),
            ColorSequenceKeypoint.new(1, Theme.CanvasBottom)
          },
          Rotation = 0,
        }, Line)

        ItemCount += 1
        return LineFuncs
      end

      local function addButton(Config)
        local Title = Config[1] or Config.Title or ""
        local Content = Config[2] or Config.Content or ""
        local Icon = GetIcon(Config[3] or Config.Icon or "rbxassetid://7734010488")
        local Callback = Config[4] or Config.Callback or function() end

        local Button = Custom:Create("Frame", {
          Name = "Button",
          LayoutOrder = ItemCount,
          Size = UDim2.new(1, 0, 0, 42)
        }, SectionAdd)

        local buttonStroke = Custom:ApplyCardStyle(Button, 6)

        local ButtonTitle = Custom:Create("TextLabel", {
          Name = "ButtonTitle",
          Font = Fonts.Bold,
          Text = Title,
          TextColor3 = Theme.TextPrimary,
          TextSize = 14,
          LineHeight = 1.05,
          TextWrapped = true,
          TextXAlignment = Enum.TextXAlignment.Left,
          TextYAlignment = Enum.TextYAlignment.Top,
          BackgroundTransparency = 1,
          BorderSizePixel = 0,
          Position = UDim2.new(0, 10, 0, CARD_PAD_TOP),
          Size = UDim2.new(1, -54, 0, 16)
        }, Button)

        local ButtonContent = Custom:Create("TextLabel", {
          Name = "ButtonContent",
          Font = Fonts.Medium,
          Text = Content,
          TextColor3 = Theme.TextSecondary,
          TextSize = 13,
          LineHeight = 1.08,
          TextTransparency = 0,
          TextWrapped = true,
          TextXAlignment = Enum.TextXAlignment.Left,
          TextYAlignment = Enum.TextYAlignment.Top,
          BackgroundTransparency = 1,
          BorderSizePixel = 0,
          Position = UDim2.new(0, 10, 0, 27),
          Size = UDim2.new(1, -54, 0, 17)
        }, Button)

        bindItemResize(Button, ButtonTitle, ButtonContent, {
          widthOffset = -54,
          minContentHeight = 14,
          contentGap = 2,
          hideWhenEmpty = true,
          centerTitleWhenEmpty = true,
          emptyFrameHeight = 38,
          minFrameHeight = 42,
          tabOrder = tabOrder,
          tabPage = ScrolLayers,
          sectionRecord = sectionRecord,
          onResized = UpdateSizeSection
        })

        local ButtonButton = Custom:Create("TextButton", {
          Name = "ButtonButton",
          Text = "",
          AutoButtonColor = false,
          BackgroundTransparency = 1,
          BorderSizePixel = 0,
          Size = UDim2.new(1, 0, 1, 0)
        }, Button)

        local FeatureFrame1 = Custom:Create("Frame", {
          Name = "FeatureFrame",
          AnchorPoint = Vector2.new(1, 0.5),
          BackgroundColor3 = Theme.SurfaceRaised,
          BackgroundTransparency = 0,
          BorderSizePixel = 0,
          Position = UDim2.new(1, -10, 0.5, 0),
          Size = UDim2.new(0, 26, 0, 26)
        }, Button)
        Custom:Create("UICorner", { CornerRadius = UDim.new(0, 6) }, FeatureFrame1)

        local ButtonFeatureImg = Custom:Create("ImageLabel", {
          Name = "FeatureImg",
          Image = Icon,
          ImageColor3 = Theme.TextSecondary,
          AnchorPoint = Vector2.new(0.5, 0.5),
          BackgroundTransparency = 1,
          BorderSizePixel = 0,
          Position = UDim2.new(0.5, 0, 0.5, 0),
          Size = UDim2.new(0, 14, 0, 14)
        }, FeatureFrame1)

        Custom:BindCardHover(ButtonButton, Button, buttonStroke, ButtonFeatureImg)

        ButtonButton.Activated:Connect(function(input)
          CircleClick(ButtonButton, input)

          local ok, err = pcall(Callback)
          if not ok then
            warn("[Dyntic UI] Button callback error (" .. tostring(Title) .. "): " .. tostring(err))
          end
        end)

        if cfgMgr and not (tabIgnoreConfig or sectionIgnoreConfig) then
          cfgMgr:noteActivity(false)
        end

        ItemCount += 1
        return ButtonContent
      end

      function Item:AddButton(Config)
        addButton(Config)
        return {}
      end

      function Item:AddWindowShortcut()
        if destroyed or shortcutAdded then return end
        shortcutAdded = true
        if UserInputService.KeyboardEnabled then
          windowShortcut = createWindowShortcut(addButton, trackWindowConn)
        else
          self:AddParagraph({
            Title = "Window controls",
            Content = "Tap the minus button to minimize the window. Tap the Dyntic icon to restore it."
          })
        end
      end

      function Item:AddToggle(Config)
        Config = type(Config) == "table" and Config or {}
        local Title = Config[1] or Config.Title or ""
        local Content = Config[2] or Config.Content or ""
        local Default = false
        if Config[3] ~= nil then
          Default = (Config[3] == true)
        elseif Config.Default ~= nil then
          Default = (Config.Default == true)
        end
        local Callback = Config[4] or Config.Callback or function() end

        local Funcs_Toggle = { Value = Default }

        local Toggle = Custom:Create("Frame", {
          Name = "Toggle",
          LayoutOrder = ItemCount,
          Size = UDim2.new(1, 0, 0, 42)
        }, SectionAdd)

        local toggleStroke = Custom:ApplyCardStyle(Toggle, 6)

        local ToggleTitle = Custom:Create("TextLabel", {
          Name = "ToggleTitle",
          Font = Fonts.Bold,
          Text = Title,
          TextSize = 14,
          LineHeight = 1.05,
          TextWrapped = true,
          TextColor3 = Theme.TextPrimary,
          TextXAlignment = Enum.TextXAlignment.Left,
          TextYAlignment = Enum.TextYAlignment.Top,
          BackgroundTransparency = 1,
          BorderSizePixel = 0,
          Position = UDim2.new(0, 10, 0, CARD_PAD_TOP),
          Size = UDim2.new(1, -64, 0, 16)
        }, Toggle)

        local ToggleContent = Custom:Create("TextLabel", {
          Name = "ToggleContent",
          Font = Fonts.Medium,
          Text = Content,
          TextSize = 13,
          LineHeight = 1.08,
          TextColor3 = Theme.TextSecondary,
          TextTransparency = 0,
          TextWrapped = true,
          TextXAlignment = Enum.TextXAlignment.Left,
          TextYAlignment = Enum.TextYAlignment.Top,
          BackgroundTransparency = 1,
          BorderSizePixel = 0,
          Position = UDim2.new(0, 10, 0, 27),
          Size = UDim2.new(1, -64, 0, 17)
        }, Toggle)

        bindItemResize(Toggle, ToggleTitle, ToggleContent, {
          widthOffset = -64,
          minContentHeight = 14,
          contentGap = 2,
          hideWhenEmpty = true,
          centerTitleWhenEmpty = true,
          emptyFrameHeight = 36,
          minFrameHeight = 42,
          tabOrder = tabOrder,
          tabPage = ScrolLayers,
          sectionRecord = sectionRecord,
          onResized = UpdateSizeSection
        })

        local ToggleButton = Custom:Create("TextButton", {
          Name = "ToggleButton",
          Text = "",
          AutoButtonColor = false,
          BackgroundTransparency = 1,
          BorderSizePixel = 0,
          Size = UDim2.new(1, 0, 1, 0)
        }, Toggle)

        local FeatureFrame2 = Custom:Create("Frame", {
          Name = "FeatureFrame2",
          AnchorPoint = Vector2.new(1, 0.5),
          BackgroundColor3 = Theme.TrackOff,
          BackgroundTransparency = 0,
          BorderSizePixel = 0,
          Position = UDim2.new(1, -10, 0.5, 0),
          Size = UDim2.new(0, 34, 0, 18)
        }, Toggle)

        Custom:Create("UICorner", {
          CornerRadius = UDim.new(1, 0)
        }, FeatureFrame2)

        local UIStroke8 = Custom:Create("UIStroke", {
          Color = Theme.TrackStrokeOff,
          Thickness = 1,
          Transparency = 0.15
        }, FeatureFrame2)

        local ToggleCircle = Custom:Create("Frame", {
          Name = "ToggleCircle",
          AnchorPoint = Vector2.new(0, 0.5),
          BackgroundColor3 = Theme.KnobOff,
          BorderSizePixel = 0,
          Size = UDim2.new(0, 12, 0, 12),
          Position = UDim2.new(0, 3, 0.5, 0)
        }, FeatureFrame2)

        Custom:Create("UICorner", {
          CornerRadius = UDim.new(1, 0)
        }, ToggleCircle)

        Custom:BindCardHover(ToggleButton, Toggle, toggleStroke)

        local function ToggleAnimation(isOn)
          local TitleColor = isOn and Theme.TextBright or Theme.TextPrimary
          local CirclePosition = isOn and UDim2.new(0, 19, 0.5, 0) or UDim2.new(0, 3, 0.5, 0)
          local StrokeColor = isOn and Theme.Accent or Theme.TrackStrokeOff
          local StrokeTransparency = isOn and 0 or 0.15
          local FrameColor = isOn and Theme.Accent or Theme.TrackOff
          local CircleColor = isOn and Theme.TextBright or Theme.KnobOff

          local tweenInfo = TweenInfo.new(0.16, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

          TweenService:Create(ToggleTitle, tweenInfo, { TextColor3 = TitleColor }):Play()
          TweenService:Create(ToggleCircle, tweenInfo, { Position = CirclePosition, BackgroundColor3 = CircleColor }):Play()
          TweenService:Create(UIStroke8, tweenInfo, { Color = StrokeColor, Transparency = StrokeTransparency }):Play()
          TweenService:Create(FeatureFrame2, tweenInfo, { BackgroundColor3 = FrameColor, BackgroundTransparency = 0 }):Play()
        end

        ToggleButton.Activated:Connect(function(input)
          CircleClick(ToggleButton, input)
          Funcs_Toggle:Set(not Funcs_Toggle.Value)
        end)

        function Funcs_Toggle:Set(Value)
          if destroyed then return false end
          local boolVal = (Value == true)
          Funcs_Toggle.Value = boolVal
          ToggleAnimation(boolVal)
          local ok, err = pcall(Callback, boolVal)
          if not ok then
            warn("[Dyntic UI] Toggle callback error (" .. tostring(Title) .. "): " .. tostring(err))
          end
          return ok
        end
        Funcs_Toggle:Set(Funcs_Toggle.Value)

        registerSetting(Config, Title, "Toggle", Funcs_Toggle, Default)

        ItemCount += 1
        return Funcs_Toggle
      end

      function Item:AddSlider(Config)
        Config = type(Config) == "table" and Config or {}
        local Title = Config[1] or Config.Title or ""
        local Content = Config[2] or Config.Content or ""
        local Increment = Config[3] or Config.Increment or 1
        local Min = (Config[4] ~= nil) and Config[4] or ((Config.Min ~= nil) and Config.Min or 0)
        local Max = (Config[5] ~= nil) and Config[5] or ((Config.Max ~= nil) and Config.Max or 100)
        local Default = (Config[6] ~= nil) and Config[6] or ((Config.Default ~= nil) and Config.Default or 50)
        local Callback = Config[7] or Config.Callback or function() end

        if Max < Min then
          Min, Max = Max, Min
        end
        if not Increment or Increment <= 0 then
          Increment = 1
        end

        local Funcs_Slider = { Value = Default }

        local Slider = Custom:Create("Frame", {
          LayoutOrder = ItemCount,
          Size = UDim2.new(1, 0, 0, 48),
          Name = "Slider",
        }, SectionAdd)

        Custom:ApplyCardStyle(Slider, 6)

        local SliderTitle = Custom:Create("TextLabel", {
          Font = Fonts.Bold,
          Text = Title,
          TextColor3 = Theme.TextPrimary,
          TextSize = 14,
          LineHeight = 1.05,
          TextWrapped = true,
          TextXAlignment = Enum.TextXAlignment.Left,
          TextYAlignment = Enum.TextYAlignment.Top,
          BackgroundTransparency = 1,
          BorderSizePixel = 0,
          Position = UDim2.new(0, 10, 0, CARD_PAD_TOP),
          Size = UDim2.new(1, -212, 0, 16),
          Name = "SliderTitle",
        }, Slider)

        local SliderContent = Custom:Create("TextLabel", {
          Font = Fonts.Medium,
          Text = Content,
          TextColor3 = Theme.TextSecondary,
          TextSize = 13,
          LineHeight = 1.08,
          TextTransparency = 0,
          TextWrapped = true,
          TextXAlignment = Enum.TextXAlignment.Left,
          TextYAlignment = Enum.TextYAlignment.Top,
          BackgroundTransparency = 1,
          BorderSizePixel = 0,
          Position = UDim2.new(0, 10, 0, 27),
          Size = UDim2.new(1, -212, 0, 17),
          Name = "SliderContent",
        }, Slider)

        SliderContent.Visible = (Content ~= "")
        bindItemResize(Slider, SliderTitle, SliderContent, {
          widthOffset = -212,
          minContentHeight = 14,
          contentGap = 2,
          hideWhenEmpty = true,
          emptyFrameHeight = 42,
          minFrameHeight = 48,
          centerTitleWhenEmpty = true,
          tabOrder = tabOrder,
          tabPage = ScrolLayers,
          sectionRecord = sectionRecord,
          onResized = UpdateSizeSection
        })

        local SliderInput = Custom:Create("Frame", {
          AnchorPoint = Vector2.new(1, 0.5),
          BackgroundColor3 = Theme.InputBg,
          BackgroundTransparency = 0,
          BorderSizePixel = 0,
          Position = UDim2.new(1, -10, 0.5, 0),
          Size = UDim2.new(0, 48, 0, 22),
          Name = "SliderInput",
        }, Slider)

        Custom:Create("UICorner", {
          CornerRadius = UDim.new(0, 6),
        }, SliderInput)

        local InputStroke = Custom:Create("UIStroke", {
          Color = Theme.BorderInput,
          Thickness = 1,
          Transparency = 0.15,
        }, SliderInput)

        local TextBox = Custom:Create("TextBox", {
          Font = Fonts.Bold,
          Text = tostring(Default),
          TextColor3 = Theme.TextPrimary,
          TextSize = 14,
          TextXAlignment = Enum.TextXAlignment.Center,
          ClearTextOnFocus = false,
          BackgroundTransparency = 1,
          BorderSizePixel = 0,
          AnchorPoint = Vector2.new(0.5, 0.5),
          Position = UDim2.new(0.5, 0, 0.5, 0),
          Size = UDim2.new(1, -6, 1, 0),
        }, SliderInput)

        local SliderHit = Custom:Create("Frame", {
          AnchorPoint = Vector2.new(1, 0.5),
          BackgroundTransparency = 1,
          BorderSizePixel = 0,
          Position = UDim2.new(1, -68, 0.5, 0),
          Size = UDim2.new(0, 124, 0, UserInputService.TouchEnabled and 36 or 24),
          Name = "SliderHit",
        }, Slider)

        local SliderFrame = Custom:Create("Frame", {
          AnchorPoint = Vector2.new(0.5, 0.5),
          BackgroundColor3 = Theme.SliderTrack,
          BackgroundTransparency = 0,
          BorderSizePixel = 0,
          Position = UDim2.new(0.5, 0, 0.5, 0),
          Size = UDim2.new(1, -16, 0, 5),
          Name = "SliderFrame",
        }, SliderHit)

        Custom:Create("UICorner", {
          CornerRadius = UDim.new(1, 0),
        }, SliderFrame)

        local TrackStroke = Custom:Create("UIStroke", {
          Color = Theme.SliderTrackStroke,
          Thickness = 1,
          Transparency = 0.2,
        }, SliderFrame)

        local SliderDraggable = Custom:Create("Frame", {
          AnchorPoint = Vector2.new(0, 0.5),
          BackgroundColor3 = Theme.Accent,
          BorderSizePixel = 0,
          Position = UDim2.new(0, 0, 0.5, 0),
          Size = UDim2.new(0, 0, 1, 0),
          Name = "SliderDraggable",
        }, SliderFrame)

        Custom:Create("UICorner", {
          CornerRadius = UDim.new(1, 0),
        }, SliderDraggable)

        local SliderCircle = Custom:Create("Frame", {
          AnchorPoint = Vector2.new(0.5, 0.5),
          BackgroundColor3 = Theme.TextBright,
          BorderSizePixel = 0,
          Position = UDim2.new(0, 0, 0.5, 0),
          Size = UDim2.new(0, 12, 0, 12),
          ZIndex = 3,
          Name = "SliderCircle",
        }, SliderFrame)

        Custom:Create("UICorner", {
          CornerRadius = UDim.new(1, 0),
        }, SliderCircle)

        Custom:Create("UIStroke", {
          Color = Theme.CanvasBottom,
          Thickness = 2,
          Transparency = 0.1,
        }, SliderCircle)

        local Dragging = false
        local IsUpdatingText = false

        local inverseStep = 1 / Increment
        local stepString = tostring(Increment)
        local dot = string.find(stepString, ".", 1, true)
        local precision = dot and (#stepString - dot) or 0
        local stepFormat = "%." .. precision .. "f"
        local function roundToStep(value)
          local rounded = math.floor(value * inverseStep + 0.5) / inverseStep
          return tonumber(string.format(stepFormat, rounded)) or rounded
        end

        function Funcs_Slider:Set(Value, Silent)
          if destroyed then return false end
          local Numeric = tonumber(Value)
          if not Numeric or Numeric ~= Numeric or Numeric == math.huge or Numeric == -math.huge then
            Numeric = Min
          end
          Numeric = math.clamp(roundToStep(Numeric), Min, Max)
          if Silent and Dragging and Funcs_Slider.Value == Numeric then return true end
          Funcs_Slider.Value = Numeric

          IsUpdatingText = true
          TextBox.Text = tostring(Numeric)
          IsUpdatingText = false

          local Range = Max - Min
          local Scale = (Range ~= 0) and math.clamp((Numeric - Min) / Range, 0, 1) or 0
          local AnimInfo = TweenInfo.new(0.08, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
          TweenService:Create(SliderDraggable, AnimInfo, { Size = UDim2.fromScale(Scale, 1) }):Play()
          TweenService:Create(SliderCircle, AnimInfo, { Position = UDim2.new(Scale, 0, 0.5, 0) }):Play()

          if not Silent then
            local ok, err = pcall(Callback, Funcs_Slider.Value)
            if not ok then
              warn("[Dyntic UI] Slider callback error (" .. tostring(Title) .. "): " .. tostring(err))
            end
            return ok
          end
          return true
        end

        local function UpdateFromInputX(InputPosX)
          local AbsSizeX = math.max(1, SliderFrame.AbsoluteSize.X)
          local SizeScale = math.clamp((InputPosX - SliderFrame.AbsolutePosition.X) / AbsSizeX, 0, 1)
          Funcs_Slider:Set(Min + ((Max - Min) * SizeScale), true)
        end

        local HoverInfo = TweenInfo.new(0.14, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
        SliderHit.MouseEnter:Connect(function()
          TweenService:Create(SliderCircle, HoverInfo, { Size = UDim2.new(0, 14, 0, 14) }):Play()
          TweenService:Create(TrackStroke, HoverInfo, { Color = Theme.BorderHover, Transparency = 0.05 }):Play()
        end)

        SliderHit.MouseLeave:Connect(function()
          if not Dragging then
            TweenService:Create(SliderCircle, HoverInfo, { Size = UDim2.new(0, 12, 0, 12) }):Play()
            TweenService:Create(TrackStroke, HoverInfo, { Color = Theme.SliderTrackStroke, Transparency = 0.2 }):Play()
          end
        end)

        local function finishSliderDrag()
          Dragging = false
          if destroyed or not Slider.Parent then return end
          TweenService:Create(SliderCircle, HoverInfo, { Size = UDim2.new(0, 12, 0, 12) }):Play()
          TweenService:Create(TrackStroke, HoverInfo, { Color = Theme.SliderTrackStroke, Transparency = 0.2 }):Play()
          TweenService:Create(InputStroke, HoverInfo, { Color = Theme.BorderInput, Transparency = 0.15 }):Play()
          local ok, err = pcall(Callback, Funcs_Slider.Value)
          if not ok then warn("[Dyntic UI] Slider callback error", err) end
        end

        SliderHit.InputBegan:Connect(function(input)
          if destroyed or not Slider.Parent then return end
          local lastX = input.Position.X
          local captured = capturePointer(input, function(position)
            if not destroyed and Slider.Parent and position.X ~= lastX then
              lastX = position.X
              UpdateFromInputX(lastX)
            end
          end, finishSliderDrag)
          if not captured then return end
          Dragging = true
          UpdateFromInputX(lastX)
          TweenService:Create(SliderCircle, HoverInfo, { Size = UDim2.new(0, 14, 0, 14) }):Play()
          TweenService:Create(InputStroke, HoverInfo, { Color = Theme.Accent, Transparency = 0 }):Play()
        end)

        TextBox:GetPropertyChangedSignal("Text"):Connect(function()
          if IsUpdatingText then
            return
          end
          local Raw = TextBox.Text
          local Pattern = (Increment < 1 or Min < 0) and "[^%d%.%-]" or "[^%d]"
          local Filtered = Raw:gsub(Pattern, "")
          if Filtered ~= Raw then
            IsUpdatingText = true
            TextBox.Text = Filtered
            IsUpdatingText = false
          end
        end)

        TextBox.Focused:Connect(function()
          TweenService:Create(InputStroke, HoverInfo, { Color = Theme.Accent, Transparency = 0 }):Play()
        end)

        TextBox.FocusLost:Connect(function()
          TweenService:Create(InputStroke, HoverInfo, { Color = Theme.BorderInput, Transparency = 0.15 }):Play()
          local Parsed = tonumber(TextBox.Text)
          if Parsed then
            Funcs_Slider:Set(Parsed)
          else
            Funcs_Slider:Set(Funcs_Slider.Value, true)
          end
        end)

        Funcs_Slider:Set(tonumber(Default))

        registerSetting(Config, Title, "Slider", Funcs_Slider, Funcs_Slider.Value)

        ItemCount += 1
        return Funcs_Slider
      end

      function Item:AddInput(Config)
        Config = type(Config) == "table" and Config or {}
        local Title = Config[1] or Config.Title or ""
        local Content = Config[2] or Config.Content or ""
        local rawDefault = (Config[3] ~= nil) and Config[3] or Config.Default
        local Default = tostring(rawDefault == nil and "" or rawDefault)
        local Callback = Config[4] or Config.Callback or function() end
        local Funcs_Input = { Value = Default }

        local Input = Custom:Create("Frame", {
          LayoutOrder = ItemCount,
          Size = UDim2.new(1, 0, 0, 44),
          Name = "Input",
        }, SectionAdd)

        Custom:ApplyCardStyle(Input, 6)

        local InputTitle = Custom:Create("TextLabel", {
          Font = Fonts.Bold,
          Text = Title,
          TextColor3 = Theme.TextPrimary,
          TextSize = 14,
          LineHeight = 1.05,
          TextWrapped = true,
          TextXAlignment = Enum.TextXAlignment.Left,
          TextYAlignment = Enum.TextYAlignment.Top,
          BackgroundTransparency = 1,
          BorderSizePixel = 0,
          Position = UDim2.new(0, 10, 0, CARD_PAD_TOP),
          Size = UDim2.new(1, -178, 0, 16),
          Name = "InputTitle",
        }, Input)

        local InputContent = Custom:Create("TextLabel", {
          Font = Fonts.Medium,
          Text = Content,
          TextColor3 = Theme.TextSecondary,
          TextSize = 13,
          LineHeight = 1.08,
          TextTransparency = 0,
          TextWrapped = true,
          TextXAlignment = Enum.TextXAlignment.Left,
          TextYAlignment = Enum.TextYAlignment.Top,
          BackgroundTransparency = 1,
          BorderSizePixel = 0,
          Position = UDim2.new(0, 10, 0, 27),
          Size = UDim2.new(1, -178, 0, 17),
          Name = "InputContent",
          Parent = Input
        })

        bindItemResize(Input, InputTitle, InputContent, {
          widthOffset = -178,
          minContentHeight = 14,
          contentGap = 2,
          hideWhenEmpty = true,
          centerTitleWhenEmpty = true,
          emptyFrameHeight = 44,
          minFrameHeight = 44,
          tabOrder = tabOrder,
          tabPage = ScrolLayers,
          sectionRecord = sectionRecord,
          onResized = UpdateSizeSection
        })

        local InputFrame = Custom:Create("Frame", {
          AnchorPoint = Vector2.new(1, 0.5),
          ClipsDescendants = true,
          Position = UDim2.new(1, -10, 0.5, 0),
          Size = UDim2.new(0, 148, 0, 30),
          Name = "InputFrame"
        }, Input)

        local inputPillStroke = Custom:ApplyPillStyle(InputFrame, 6)

        local clearOnFocus = true
        if Config.ClearTextOnFocus ~= nil then
          clearOnFocus = (Config.ClearTextOnFocus == true)
        end

        local InputTextBox = Custom:Create("TextBox", {
          CursorPosition = -1,
          Font = Fonts.Medium,
          PlaceholderColor3 = Theme.TextMuted,
          PlaceholderText = Config.PlaceholderText or "Enter value...",
          ClearTextOnFocus = clearOnFocus,
          Text = "",
          TextColor3 = Theme.TextPrimary,
          TextSize = 13,
          TextXAlignment = Enum.TextXAlignment.Left,
          AnchorPoint = Vector2.new(0, 0.5),
          BackgroundTransparency = 1,
          BorderSizePixel = 0,
          Position = UDim2.new(0, 8, 0.5, 0),
          Size = UDim2.new(1, -16, 1, -8),
          Name = "InputTextBox"
        }, InputFrame)

        InputTextBox.Focused:Connect(function()
          TweenService:Create(inputPillStroke, TweenInfo.new(0.14), { Color = Theme.Accent, Transparency = 0 }):Play()
        end)

        function Funcs_Input:GetRawText()
          return InputTextBox.Text
        end

        function Funcs_Input:Set(Value)
          if destroyed then return false end
          local strVal = tostring(Value == nil and "" or Value)
          InputTextBox.Text = strVal
          Funcs_Input.Value = strVal
          local ok, err = pcall(Callback, strVal)
          if not ok then
            warn("[Dyntic UI] Input callback error (" .. tostring(Title) .. "): " .. tostring(err))
          end
          return ok
        end

        InputTextBox.FocusLost:Connect(function()
          TweenService:Create(inputPillStroke, TweenInfo.new(0.14), { Color = Theme.BorderInput, Transparency = 0.15 }):Play()
          Funcs_Input:Set(InputTextBox.Text)
        end)

        Funcs_Input:Set(Default)

        registerSetting(Config, Title, "Input", Funcs_Input, Funcs_Input.Value)

        ItemCount += 1
        return Funcs_Input
      end

      function Item:AddDropdown(Config)
        Config = type(Config) == "table" and Config or {}
        local Title = Config[1] or Config.Title or ""
        local Content = Config[2] or Config.Content or ""
        local Multi = false
        if Config[3] ~= nil then
          Multi = (Config[3] == true)
        elseif Config.Multi ~= nil then
          Multi = (Config.Multi == true)
        end
        local rawOptions = Config[4] or Config.Options or {}
        local rawDefault = (Config[5] ~= nil) and Config[5] or Config.Default
        local Callback = Config[6] or Config.Callback or function() end

        local initValue = ConfigManagerModule.normalizeDropdownValue(rawDefault, Multi)
        local Funcs_Dropdown = { Value = initValue, Options = {}, Multi = Multi, _configApplied = false }

        local Dropdown = Custom:Create("Frame", {
          LayoutOrder = ItemCount,
          Size = UDim2.new(1, 0, 0, 44),
          Name = "Dropdown"
        }, SectionAdd)

        local dropdownCardStroke = Custom:ApplyCardStyle(Dropdown, 6)

        local DropdownButton = Custom:Create("TextButton", {
          Text = "",
          AutoButtonColor = false,
          BackgroundTransparency = 1,
          BorderSizePixel = 0,
          Size = UDim2.new(1, 0, 1, 0),
          Name = "ToggleButton"
        }, Dropdown)

        local DropdownTitle = Custom:Create("TextLabel", {
          Font = Fonts.Bold,
          Text = Title,
          TextColor3 = Theme.TextPrimary,
          TextSize = 14,
          LineHeight = 1.05,
          TextWrapped = true,
          TextXAlignment = Enum.TextXAlignment.Left,
          TextYAlignment = Enum.TextYAlignment.Top,
          BackgroundTransparency = 1,
          BorderSizePixel = 0,
          Position = UDim2.new(0, 10, 0, CARD_PAD_TOP),
          Size = UDim2.new(1, -178, 0, 16),
          Name = "DropdownTitle",
          Parent = Dropdown
        })

        local DropdownContent = Custom:Create("TextLabel", {
          Font = Fonts.Medium,
          Text = Content,
          TextColor3 = Theme.TextSecondary,
          TextSize = 13,
          LineHeight = 1.08,
          TextTransparency = 0,
          TextWrapped = true,
          TextXAlignment = Enum.TextXAlignment.Left,
          TextYAlignment = Enum.TextYAlignment.Top,
          BackgroundTransparency = 1,
          BorderSizePixel = 0,
          Position = UDim2.new(0, 10, 0, 27),
          Size = UDim2.new(1, -178, 0, 17),
          Name = "DropdownContent",
          Parent = Dropdown
        })

        local dropdownOrder = CountDropdown
        local SelectOptionsFrame = Custom:Create("Frame", {
          AnchorPoint = Vector2.new(1, 0.5),
          Position = UDim2.new(1, -10, 0.5, 0),
          Size = UDim2.new(0, 148, 0, 30),
          Name = "SelectOptionsFrame",
          LayoutOrder = dropdownOrder
        }, Dropdown)

        local dropdownPillStroke = Custom:ApplyPillStyle(SelectOptionsFrame, 6)
        Custom:BindCardHover(DropdownButton, Dropdown, dropdownCardStroke)

        local OptionSelecting = Custom:Create("TextLabel", {
          Font = Fonts.Medium,
          Text = "",
          TextColor3 = Theme.TextMuted,
          TextSize = 13,
          LineHeight = 1.05,
          TextTransparency = 0,
          TextWrapped = true,
          TextXAlignment = Enum.TextXAlignment.Left,
          TextYAlignment = Enum.TextYAlignment.Center,
          AnchorPoint = Vector2.new(0, 0.5),
          BackgroundTransparency = 1,
          BorderSizePixel = 0,
          Position = UDim2.new(0, 8, 0.5, 0),
          Size = UDim2.new(1, -32, 1, -8),
          Name = "OptionSelecting",
        }, SelectOptionsFrame)

        local currentDropdownBoxHeight = 30
        local refreshDropdownSize = nil

        local function onPillMeasured()
          if OptionSelecting.Parent and not destroyed then refreshDropdownSize() end
        end
        local function measureDropdownPillOnly()
          local selText = OptionSelecting.Text or ""
          local selOpts = {
            fontFace = GetFontFace(OptionSelecting),
            lineHeight = OptionSelecting.LineHeight,
            richText = OptionSelecting.RichText,
            widthPadding = 4,
            heightBuffer = 4
          }
          local selBounds, isExact = MeasureTextSize(selText, OptionSelecting.TextSize, OptionSelecting.Font, 116, selOpts)
          if not isExact and selText ~= "" then
            RequestExactTextBounds(selText, OptionSelecting.TextSize, OptionSelecting.Font, 116, selOpts, onPillMeasured)
          end
          local selH = selBounds and math.max(14, selBounds.Y) or 14
          currentDropdownBoxHeight = math.max(30, selH + 10)
          if SelectOptionsFrame.Size.Y.Offset ~= currentDropdownBoxHeight then
            SelectOptionsFrame.Size = UDim2.new(0, 148, 0, currentDropdownBoxHeight)
          end
        end

        refreshDropdownSize = bindItemResize(Dropdown, DropdownTitle, DropdownContent, {
          widthOffset = -178,
          minContentHeight = 14,
          contentGap = 2,
          hideWhenEmpty = true,
          centerTitleWhenEmpty = true,
          emptyFrameHeight = 44,
          minFrameHeight = 44,
          beforeMeasure = measureDropdownPillOnly,
          extraHeightFn = function()
            return currentDropdownBoxHeight + 14
          end,
          tabOrder = tabOrder,
          tabPage = ScrolLayers,
          sectionRecord = sectionRecord,
          onResized = UpdateSizeSection
        })

        local UpdateDropdownLayout = refreshDropdownSize

        local OptionImg = Custom:Create("ImageLabel", {
          Image = "rbxassetid://10709790948",
          ImageColor3 = Theme.TextSecondary,
          AnchorPoint = Vector2.new(1, 0.5),
          BackgroundTransparency = 1,
          BorderSizePixel = 0,
          Position = UDim2.new(1, -7, 0.5, 0),
          Size = UDim2.new(0, 15, 0, 15),
          Name = "OptionImg",
        }, SelectOptionsFrame)

        DropdownButton.Activated:Connect(function()
          if not MoreBlur.Visible or isDropdownClosing then
            isDropdownClosing = false
            if activeDropdownStroke and activeDropdownStroke ~= dropdownPillStroke then
              TweenService:Create(activeDropdownStroke, TweenInfo.new(0.14), { Color = Theme.BorderInput, Transparency = 0.15 }):Play()
            end
            if activeDropdownArrow and activeDropdownArrow ~= OptionImg then
              TweenService:Create(activeDropdownArrow, TweenInfo.new(0.14), { Rotation = 0 }):Play()
            end
            activeDropdownStroke = dropdownPillStroke
            activeDropdownArrow = OptionImg
            TweenService:Create(dropdownPillStroke, TweenInfo.new(0.16), { Color = Theme.Accent, Transparency = 0 }):Play()
            TweenService:Create(OptionImg, TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Rotation = 180 }):Play()

            showDropdownPage(dropdownOrder)
            MoreBlur.Visible = true

            local openInfo = TweenInfo.new(0.20, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
            TweenService:Create(MoreBlur, openInfo, { BackgroundTransparency = 0.45 }):Play()
            TweenService:Create(DropdownSelect, openInfo, { Position = UDim2.new(1, -10, 0.5, 0) }):Play()
          end
        end)

        local ScrollSelect = Custom:Create("ScrollingFrame", {
          CanvasSize = UDim2.new(0, 0, 0, 0),
          ScrollBarImageColor3 = Theme.BorderHover,
          ScrollBarImageTransparency = 0.35,
          ScrollBarThickness = 2,
          VerticalScrollBarInset = Enum.ScrollBarInset.ScrollBar,
          ClipsDescendants = true,
          Active = true,
          LayoutOrder = dropdownOrder,
          BackgroundTransparency = 1,
          BorderSizePixel = 0,
          Position = UDim2.new(0, 0, 0, 0),
          Size = UDim2.new(1, 0, 1, 0),
          Visible = false,
          Name = "ScrollSelect",
        }, DropdownFolder)
        dropdownPages[dropdownOrder] = ScrollSelect
        local optionRefreshers = {}
        allDropdownOptions[ScrollSelect] = optionRefreshers
        ScrollSelect.Destroying:Connect(function()
          allDropdownOptions[ScrollSelect] = nil
          dropdownPages[dropdownOrder] = nil
          table.clear(optionRefreshers)
        end)

        local DropListLayout = Custom:Create("UIListLayout", {
          Padding = UDim.new(0, 3),
          SortOrder = Enum.SortOrder.LayoutOrder,
        }, ScrollSelect)

        Custom:Create("UIPadding", {
          PaddingLeft = UDim.new(0, 1),
          PaddingRight = UDim.new(0, 1),
          PaddingTop = UDim.new(0, 1),
          PaddingBottom = UDim.new(0, 2),
        }, ScrollSelect)

        local function UpdateCanvasSize()
          local scale = getReadyScale()
          if not scale then return end
          local contentY = math.floor((DropListLayout.AbsoluteContentSize.Y / scale) + 0.5)
          ScrollSelect.CanvasSize = UDim2.new(0, 0, 0, contentY + 6)
        end

        DropListLayout:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(UpdateCanvasSize)
        registerScrollFrame(ScrollSelect, UpdateCanvasSize)

        local SearchBar = Custom:Create("TextBox", {
          Font = Fonts.Medium,
          PlaceholderText = "Search options...",
          PlaceholderColor3 = Theme.TextMuted,
          Text = "",
          TextColor3 = Theme.TextPrimary,
          TextSize = 13,
          TextXAlignment = Enum.TextXAlignment.Left,
          LayoutOrder = -1,
          Size = UDim2.new(1, 0, 0, 26),
          Name = "SearchBar"
        }, ScrollSelect)

        local searchPillStroke = Custom:ApplyPillStyle(SearchBar, 5)
        Custom:Create("UIPadding", {
          PaddingLeft = UDim.new(0, 10),
          PaddingRight = UDim.new(0, 8),
        }, SearchBar)
        SearchBar.Focused:Connect(function()
          TweenService:Create(searchPillStroke, TweenInfo.new(0.14), { Color = Theme.Accent, Transparency = 0 }):Play()
        end)
        SearchBar.FocusLost:Connect(function()
          TweenService:Create(searchPillStroke, TweenInfo.new(0.14), { Color = Theme.BorderInput, Transparency = 0.15 }):Play()
        end)

        local NoResultsLabel = Custom:Create("TextLabel", {
          Font = Fonts.Medium,
          Text = "No matching options",
          TextColor3 = Theme.TextMuted,
          TextSize = 13,
          TextXAlignment = Enum.TextXAlignment.Center,
          BackgroundTransparency = 1,
          BorderSizePixel = 0,
          LayoutOrder = 999999,
          Size = UDim2.new(1, 0, 0, 32),
          Visible = false,
          Name = "NoResultsLabel",
        }, ScrollSelect)

        SearchBar:GetPropertyChangedSignal("Text"):Connect(function()
          local SearchText = string.lower(SearchBar.Text)
          local visibleCount = 0

          for _, v in pairs(ScrollSelect:GetChildren()) do
            if v:IsA("Frame") and v.Name == "Option" then
              local OptionText = v:FindFirstChild("OptionText")
              if OptionText then
                local matched = string.find(string.lower(OptionText.Text), SearchText, 1, true) ~= nil
                v.Visible = matched
                if matched then
                  visibleCount += 1
                end
              end
            end
          end

          NoResultsLabel.Visible = (SearchText ~= "" and visibleCount == 0)
          ScrollSelect.CanvasPosition = Vector2.new(0, 0)
          resetScrollState(ScrollSelect)
          UpdateCanvasSize()
        end)

        local DropCount = 0
        local optionFrames = {}

        function Funcs_Dropdown:Clear()
          if destroyed then return end
          for _, DropFrame in pairs(ScrollSelect:GetChildren()) do
            if DropFrame.Name == "Option" then
              DropFrame:Destroy()
            end
          end
          table.clear(optionFrames)
          SearchBar.Text = ""
          NoResultsLabel.Visible = false
          Funcs_Dropdown.Value = {}
          Funcs_Dropdown.Options = {}
          OptionSelecting.Text = "Select Options"
          OptionSelecting.TextColor3 = Theme.TextMuted
          OptionSelecting.TextTransparency = 0
          DropCount = 0
          ScrollSelect.CanvasPosition = Vector2.new(0, 0)
          resetScrollState(ScrollSelect)
          UpdateDropdownLayout()
          UpdateCanvasSize()
        end

        function Funcs_Dropdown:Set(Value, Silent)
          if destroyed then return false end
          local normalized = ConfigManagerModule.normalizeDropdownValue(Value, Multi)

          for _, selItem in ipairs(normalized) do
            if not optionFrames[selItem] or not optionFrames[selItem].Parent then
              Funcs_Dropdown:AddOption(selItem)
            end

          end

          Funcs_Dropdown.Value = normalized

          local selected = {}
          for _, key in ipairs(normalized) do selected[key] = true end
          local tweenInfoInOut = TweenInfo.new(0.16, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
          for name, Drop in pairs(optionFrames) do
            if Drop.Parent then
              local isTextFound = selected[name] == true

              local Size = isTextFound and UDim2.new(0, 3, 0, 14) or UDim2.new(0, 0, 0, 0)
              local BgColor = isTextFound and Theme.TabActiveBg or Theme.TabHoverBg
              local BackgroundTransparency = isTextFound and 0.08 or 1
              local ChooseTransparency = isTextFound and 0 or 1
              local TextColor = isTextFound and Theme.TextBright or Theme.TextOption

              TweenService:Create(Drop.ChooseFrame, tweenInfoInOut, { Size = Size, BackgroundTransparency = ChooseTransparency }):Play()
              TweenService:Create(Drop, tweenInfoInOut, { BackgroundColor3 = BgColor, BackgroundTransparency = BackgroundTransparency }):Play()
              TweenService:Create(Drop.OptionText, tweenInfoInOut, { TextColor3 = TextColor }):Play()
            end
          end

          local DropdownValueTable = table.concat(Funcs_Dropdown.Value, ", ")
          local hasValue = DropdownValueTable ~= ""
          OptionSelecting.Text = hasValue and DropdownValueTable or "Select Options"
          OptionSelecting.TextColor3 = hasValue and Theme.TextPrimary or Theme.TextMuted
          OptionSelecting.TextTransparency = 0
          UpdateDropdownLayout()
          if not Silent then
            local ok, err = pcall(Callback, Funcs_Dropdown.Value)
            if not ok then
              warn("[Dyntic UI] Dropdown callback error (" .. tostring(Title) .. "): " .. tostring(err))
            end
            return ok
          end
          return true
        end

        function Funcs_Dropdown:AddOption(OptionName)
          if destroyed then return end
          OptionName = tostring(OptionName == nil and "Option" or OptionName)
          if OptionName == "" then
            return
          end
          if optionFrames[OptionName] and optionFrames[OptionName].Parent then
            if not table.find(Funcs_Dropdown.Options, OptionName) then
              table.insert(Funcs_Dropdown.Options, OptionName)
            end
            return
          end

          local Option = Custom:Create("Frame", {
            BackgroundColor3 = Theme.TabHoverBg,
            BackgroundTransparency = 1,
            BorderSizePixel = 0,
            LayoutOrder = DropCount,
            Size = UDim2.new(1, 0, 0, 30),
            Name = "Option"
          }, ScrollSelect)
          optionFrames[OptionName] = Option
          table.insert(Funcs_Dropdown.Options, OptionName)

          Custom:Create("UICorner", {
            CornerRadius = UDim.new(0, 5)
          }, Option)

          local OptionButton = Custom:Create("TextButton", {
            Text = "",
            AutoButtonColor = false,
            BackgroundTransparency = 1,
            BorderSizePixel = 0,
            Size = UDim2.new(1, 0, 1, 0),
            Name = "OptionButton"
          }, Option)

          local OptionText = Custom:Create("TextLabel", {
            Font = Fonts.Bold,
            Text = OptionName,
            TextSize = 13,
            LineHeight = 1.05,
            TextWrapped = true,
            TextColor3 = Theme.TextOption,
            TextXAlignment = Enum.TextXAlignment.Left,
            TextYAlignment = Enum.TextYAlignment.Center,
            BackgroundTransparency = 1,
            BorderSizePixel = 0,
            Position = UDim2.new(0, 16, 0, 0),
            Size = UDim2.new(1, -22, 1, 0),
            Name = "OptionText"
          }, Option)

          OptionButton.MouseEnter:Connect(function()
            if not table.find(Funcs_Dropdown.Value, OptionName) then
              TweenService:Create(Option, TweenInfo.new(0.14), { BackgroundColor3 = Theme.TabHoverBg, BackgroundTransparency = 0.25 }):Play()
              TweenService:Create(OptionText, TweenInfo.new(0.14), { TextColor3 = Theme.TextPrimary }):Play()
            end
          end)
          OptionButton.MouseLeave:Connect(function()
            if not table.find(Funcs_Dropdown.Value, OptionName) then
              TweenService:Create(Option, TweenInfo.new(0.14), { BackgroundTransparency = 1 }):Play()
              TweenService:Create(OptionText, TweenInfo.new(0.14), { TextColor3 = Theme.TextOption }):Play()
            end
          end)

          local lastOptWidth = 128
          local function UpdateOptionSize()
            if not Option or not Option.Parent then
              return
            end
            local scale = getReadyScale()
            local availW = (scale and ScrollSelect.Visible) and (OptionText.AbsoluteSize.X / scale) or lastOptWidth
            if availW <= 10 then
              availW = lastOptWidth
            else
              lastOptWidth = availW
            end
            local optMeasureOpts = {
              fontFace = GetFontFace(OptionText),
              lineHeight = OptionText.LineHeight,
              richText = OptionText.RichText,
              widthPadding = 4,
              heightBuffer = 4
            }
            local bounds, isExact = MeasureTextSize(OptionName, OptionText.TextSize, OptionText.Font, availW, optMeasureOpts)
            if not isExact then
              RequestExactTextBounds(OptionName, OptionText.TextSize, OptionText.Font, availW, optMeasureOpts, UpdateOptionSize)
            end
            local textH = bounds and math.max(13, bounds.Y) or 13
            local targetH = math.max(30, textH + 12)
            if Option.Size.Y.Offset ~= targetH then
              Option.Size = UDim2.new(1, 0, 0, targetH)
              UpdateCanvasSize()
            end
          end

          optionRefreshers[Option] = UpdateOptionSize
          Option.Destroying:Connect(function()
            optionRefreshers[Option] = nil
          end)

          UpdateOptionSize()
          OptionText:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
            if getReadyScale() and ScrollSelect.Visible then
              UpdateOptionSize()
            end
          end)

          local ChooseFrame = Custom:Create("Frame", {
            AnchorPoint = Vector2.new(0, 0.5),
            BackgroundColor3 = Theme.Accent,
            BackgroundTransparency = 1,
            BorderSizePixel = 0,
            Position = UDim2.new(0, 5, 0.5, 0),
            Size = UDim2.new(0, 0, 0, 0),
            Name = "ChooseFrame"
          }, Option)

          Custom:Create("UICorner", { CornerRadius = UDim.new(1, 0) }, ChooseFrame)

          OptionButton.Activated:Connect(function(input)
            CircleClick(OptionButton, input)

            local nextVal = {}
            for _, existing in ipairs(Funcs_Dropdown.Value) do
              table.insert(nextVal, existing)
            end
            if Multi then
              local existingIndex = table.find(nextVal, OptionName)
              if existingIndex then
                table.remove(nextVal, existingIndex)
              else
                table.insert(nextVal, OptionName)
              end
            else
              nextVal = { OptionName }
            end

            Funcs_Dropdown:Set(nextVal)
          end)

          UpdateCanvasSize()

          DropCount += 1
        end

        function Funcs_Dropdown:Refresh(RefreshList, Selecting)
          if destroyed then return end
          local prevValue = ConfigManagerModule.deepCopy(Funcs_Dropdown.Value)
          local hadConfigLoaded = (Funcs_Dropdown._configApplied == true)

          local cleanList, seen = {}, {}
          if type(RefreshList) == "table" then
            for _, Drop in ipairs(RefreshList) do
              if Drop ~= nil then
                local s = tostring(Drop)
                if s ~= "" and not seen[s] then
                  seen[s] = true
                  table.insert(cleanList, s)
                end
              end
            end
          end

          local targetSelection
          if Selecting ~= nil then
            targetSelection = ConfigManagerModule.normalizeDropdownValue(Selecting, Multi)
          elseif hadConfigLoaded and type(prevValue) == "table" and #prevValue > 0 then
            targetSelection = {}
            for _, itemVal in ipairs(prevValue) do
              if #cleanList == 0 or seen[itemVal] then
                table.insert(targetSelection, itemVal)
              end
            end
            if #targetSelection == 0 then
              targetSelection = ConfigManagerModule.normalizeDropdownValue(prevValue, Multi)
            end
          else
            targetSelection = {}
          end

          Funcs_Dropdown:Clear()

          for _, Drop in ipairs(cleanList) do
            Funcs_Dropdown:AddOption(Drop)
          end

          Funcs_Dropdown:Set(targetSelection)
        end

        Funcs_Dropdown:Refresh(rawOptions, initValue)

        registerSetting(Config, Title, "Dropdown", Funcs_Dropdown, Funcs_Dropdown.Value)

        ItemCount += 1
        CountDropdown += 1
        return Funcs_Dropdown
      end

      CountSection += 1
      ItemCount += 1
      return Item
    end

    CountTab += 1
    syncTabLayoutOrders()
    if not isConfigTab then cfgMgr:noteActivity(isCreditsTab) end
    return Sections
  end

  function Tabs:ToggleUI()
    if destroyed then return end
    if isWindowOpen then
      closeWindow()
    else
      openWindow()
    end
  end

  function Tabs:MarkUIReady()
    cfgMgr:markUIReady()
  end

  function Tabs:SaveConfig(profileName)
    return cfgMgr:saveConfig(profileName)
  end

  function Tabs:LoadConfig(profileName)
    return cfgMgr:loadConfig(profileName)
  end

  function Tabs:DeleteConfig(profileName)
    return cfgMgr:deleteConfig(profileName)
  end

  function Tabs:ListConfigs()
    return cfgMgr:listConfigs()
  end

  function Tabs:SetAutoloadConfig(profileName)
    return cfgMgr:setAutoloadConfig(profileName)
  end

  function Tabs:ClearAutoloadConfig()
    return cfgMgr:clearAutoloadConfig()
  end

  function Tabs:LoadAutoloadConfig()
    return cfgMgr:loadAutoloadConfig(false)
  end

  function Tabs:ResetConfigDefaults()
    return cfgMgr:resetConfigDefaults()
  end

  function Tabs:GetConfigRegistry()
    return cfgMgr:getRegistry()
  end

  activeWindow = Tabs
  Dyntic_Library.Unloaded = false
  initTween:Play()
  return Tabs
end

return Dyntic_Library
