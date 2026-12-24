local LIST_WIDTH = 48
local READING_WIDTH = 90
local CONTEXT_LINES = 3
local LINE_LIMIT = 20000
local ANALYSIS_LIMIT_SECONDS = 16 * 60
local SPINNER = { "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏" }

local function style(light, dark, more)
  local fields = more or {}
  fields.fg = { light = light, dark = dark }
  return rex.tui.style(fields)
end
local SELECTED = { light = "#cfe0ff", dark = "#3a4a6e" }
local S = {
  title = style("#1f2430", "#f0f2f8", { bold = true }),
  text = style("#1f2430", "#d6d9e2"),
  dim = style("#7a8194", "#7d8598"),
  selected = style("#0d1b3d", "#ffffff", { bg = SELECTED, bold = true }),
  unfocused = style("#1f2430", "#d6d9e2", { bg = { light = "#e4e7ef", dark = "#2a2e38" } }),
  error = style("#b3261e", "#ff7b72"),
  bar = style("#1a56c4", "#7fb0ff", { bold = true }),
  hunk = style("#1a56c4", "#7fb0ff"),
  file = style("#0d1b3d", "#ffffff", { bg = { light = "#e4e7ef", dark = "#2a2e38" }, bold = true }),
  add = style("#116329", "#aff5b4", { bg = { light = "#dafbe1", dark = "#12311d" } }),
  del = style("#82071e", "#ffdcd7", { bg = { light = "#ffebe9", dark = "#3c1618" } }),
}

local function clamp(n, low, high) return math.max(low, math.min(high, n)) end

local function read_file(path)
  local handle, err = io.open(path, "rb")
  if not handle then error(err, 0) end
  local text = handle:read("*a")
  handle:close()
  return text
end

local HIDDEN_CHARACTERS = {
  "\194[\128-\159\173]", "\216\156", "\225\160\142", "\226\128[\139\140\142\143\168-\174]",
  "\226\129[\160-\175]", "\239\187\191", "\243\160[\128-\135][\128-\191]",
}
local JOINER = "\226\128\141"

local function code_point(character) return ("<U+%04X>"):format(utf8.codepoint(character)) end

local function clean(text)
  text = text:gsub("\t", "    "):gsub("%c", "?")
  if not text:find("[\128-\255]") then return text end
  for _, pattern in ipairs(HIDDEN_CHARACTERS) do text = text:gsub(pattern, code_point) end
  text = text:gsub("([\32-\126])" .. JOINER, "%1<U+200D>"):gsub(JOINER .. "([\32-\126])", "<U+200D>%1")
  return text
end

local ESCAPES = { a = "\a", b = "\b", f = "\f", n = "\n", r = "\r", t = "\t", v = "\v" }

local function path_in(header)
  local quoted = header:match(' "b/(.*)"$')
  if not quoted then return header:match(" b/(.*)$") or header end
  local path = quoted:gsub("\\(.)(%d?%d?)", function(mark, digits)
    if mark:match("%d") then return string.char(tonumber(mark .. digits, 8)) end
    return (ESCAPES[mark] or mark) .. digits
  end)
  return clean(path)
end

local function load_patch(dir)
  local lines, files = {}, {}
  for line in (read_file(dir .. "/patch.diff")):gmatch("([^\n]*)\n?") do
    local at = #lines + 1
    lines[at] = line
    if line:sub(1, 11) == "diff --git " then
      if files[#files] then files[#files].last = at - 1 end
      files[#files + 1] = { first = at, path = path_in(line), added = 0, removed = 0 }
    elseif files[#files] then
      local file, mark = files[#files], line:sub(1, 1)
      if line:sub(1, 3) == "@@ " then file.in_hunk = true
      elseif file.in_hunk and mark == "+" then file.added = file.added + 1
      elseif file.in_hunk and mark == "-" then file.removed = file.removed + 1 end
    end
  end
  if files[#files] then files[#files].last = #lines end
  local session = assert(rex.json.decode(read_file(dir .. "/review.json")))
  return { title = session.title, root = session.repository.root, lines = lines, files = files }
end

local function seconds_since(timestamp)
  local year, month, day, hour, min, sec = (timestamp or ""):match("(%d+)-(%d+)-(%d+)T(%d+):(%d+):(%d+)")
  if not year then return 0 end
  local started = os.time({
    year = tonumber(year), month = tonumber(month), day = tonumber(day),
    hour = tonumber(hour), min = tonumber(min), sec = tonumber(sec), isdst = false,
  })
  local now = os.date("!*t")
  now.isdst = false
  return math.max(0, os.time(now) - started)
end

local function load_analysis(self)
  local review = self.cache.review
  local analysis = assert(rex.json.decode(read_file(self.options.session .. "/analysis.json")))
  review.status, review.failure, review.started_at = analysis.status, analysis.error, analysis.analysisStartedAt
  review.groups = { { key = "all", label = "All files", files = review.files, summary = analysis.overallSummary } }
  for _, group in ipairs(analysis.groups) do
    local members = {}
    for _, index in ipairs(group.fileIndexes) do members[#members + 1] = review.files[index + 1] end
    table.sort(members, function(a, b) return a.path < b.path end)
    review.groups[#review.groups + 1] = {
      key = group.key, label = group.label, summary = group.summary, files = members, critical = group.critical == true,
    }
  end
end

local function is_analysing(self)
  local review = self.cache.review
  return review.status == "pending" and seconds_since(review.started_at) < ANALYSIS_LIMIT_SECONDS
end

local function status_line(self)
  local review = self.cache.review
  if review.status == "ready" then return nil end
  if review.status == "pending" then
    if not is_analysing(self) then return S.error, "No analysis arrived", "Files are grouped by folder." end
    local seconds = seconds_since(review.started_at)
    local spinner = SPINNER[math.floor(rex.time.monotonic() * 10) % #SPINNER + 1]
    return S.hunk, ("%s Analysing… %d:%02d"):format(spinner, math.floor(seconds / 60), seconds % 60),
      "Files are grouped by folder for now. You can start reading."
  end
  return S.error, "Analysis failed", clean(review.failure or "no reason given")
end

local function build_tree(files)
  local root = { children = {}, count = 0 }
  local stack, previous = { root }, {}
  for _, file in ipairs(files) do
    local directories = {}
    for name in file.path:gmatch("([^/]+)/") do directories[#directories + 1] = name end
    local common = 0
    while directories[common + 1] and directories[common + 1] == previous[common + 1] do common = common + 1 end
    while #stack > common + 1 do stack[#stack] = nil end
    for depth = common + 1, #directories do
      local node = { name = directories[depth], children = {}, count = 0 }
      table.insert(stack[#stack].children, node)
      stack[#stack + 1] = node
    end
    table.insert(stack[#stack].children, { file = file, name = file.path:match("[^/]+$") or file.path })
    for _, node in ipairs(stack) do node.count = node.count + 1 end
    previous = directories
  end
  return root
end

local function add_tree_rows(rows, index, node, depth, parent, folded)
  if node.file then
    rows[#rows + 1] = { group = index, depth = depth, name = node.name, file = node.file }
    return
  end
  local name, inner = node.name, node
  while #inner.children == 1 and not inner.children[1].file do
    inner = inner.children[1]
    name = name .. "/" .. inner.name
  end
  local key = parent .. "/" .. name
  rows[#rows + 1] = { group = index, depth = depth, name = name .. "/", key = key, count = inner.count }
  if folded[key] then return end
  for _, child in ipairs(inner.children) do add_tree_rows(rows, index, child, depth + 1, key, folded) end
end

local function list_rows(self)
  if self.cache.rows then return self.cache.rows end
  local rows = {}
  for index, group in ipairs(self.cache.review.groups) do
    rows[#rows + 1] = { group = index, depth = 0 }
    if group.key == self.state.open then
      group.tree = group.tree or build_tree(group.files)
      for _, child in ipairs(group.tree.children) do
        add_tree_rows(rows, index, child, 1, group.key, self.state.folded)
      end
    end
  end
  self.cache.rows = rows
  return rows
end

local function current(self)
  local rows = list_rows(self)
  self.state.cursor = clamp(self.state.cursor, 1, #rows)
  local row = rows[self.state.cursor]
  return row, rows, self.cache.review.groups[row.group]
end

local function put_cursor_on(self, file)
  local _, _, group = current(self)
  local folded = self.state.folded
  for key in pairs(folded) do
    local directory = key:sub(1, #group.key + 1) == group.key .. "/" and key:sub(#group.key + 2) .. "/"
    if directory and file.path:sub(1, #directory) == directory then folded[key], self.cache.rows = nil, nil end
  end
  for index, row in ipairs(list_rows(self)) do
    if row.file == file then self.state.cursor = index end
  end
end

local function toggle(self)
  local row, _, group = current(self)
  self.cache.rows = nil
  if row.key then
    self.state.folded[row.key] = not self.state.folded[row.key] or nil
    return
  end
  self.state.open = self.state.open ~= group.key and group.key or nil
  for index, other in ipairs(list_rows(self)) do
    if other.group == row.group and other.depth == 0 then self.state.cursor = index end
  end
end

local function is_open(self, row, group)
  if row.key then return not self.state.folded[row.key] end
  return group.key == self.state.open
end

local function file_diff(self, file)
  if file.diff then return file.diff end
  local lines = self.cache.review.lines
  local diff = { rows = { file }, changes = {} }
  local in_hunk, change = false, nil
  for number = file.first + 1, file.last do
    local mark = lines[number]:sub(1, 1)
    in_hunk = in_hunk or lines[number]:sub(1, 3) == "@@ "
    if in_hunk then
      diff.rows[#diff.rows + 1] = number
      if mark == "+" or mark == "-" then
        if not change then
          change = { first = #diff.rows }
          diff.changes[#diff.changes + 1] = change
        end
        change.last = #diff.rows
      elseif mark ~= "\\" then change = nil end
    end
  end
  file.diff = diff
  return diff
end

local function current_diff(self) return file_diff(self, current(self).file) end

local function wrap_columns(text, width)
  local parts = {}
  if not text:find("[\128-\255]") then
    for from = 1, math.max(1, #text), width do parts[#parts + 1] = text:sub(from, from + width - 1) end
    return parts
  end
  local part, used = {}, 0
  for character in text:gmatch("[\32-\127\192-\255][\128-\191]*") do
    local size = #character == 1 and 1 or rex.text.width(character)
    if used + size > width and used > 0 then
      parts[#parts + 1] = table.concat(part)
      part, used = {}, 0
    end
    part[#part + 1], used = character, used + size
  end
  parts[#parts + 1] = table.concat(part)
  return parts
end

local function line_text(line)
  if #line <= LINE_LIMIT then return clean(line) end
  local kept = line:sub(1, LINE_LIMIT):gsub("[\192-\255][\128-\191]*$", "")
  return clean(kept) .. " … " .. (#line - #kept) .. " more bytes"
end

local function wrapped(self, diff, index)
  local width = math.max(1, (self.cache.diff_width or 80) - 2)
  if self.cache.wrap_width ~= width then self.cache.wraps, self.cache.wrap_width = {}, width end
  local row = diff.rows[index]
  local parts = self.cache.wraps[row]
  if parts then return parts end
  if type(row) == "table" then
    parts = wrap_columns(clean(row.path) .. "  +" .. row.added .. " -" .. row.removed, width)
    for at, part in ipairs(parts) do parts[at] = " " .. part end
  else
    local text = line_text(self.cache.review.lines[row])
    local mark = text:sub(1, 1)
    if mark == "+" or mark == "-" or mark == " " then text = text:sub(2) else mark = " " end
    parts = wrap_columns(text, width)
    for at, part in ipairs(parts) do parts[at] = (at == 1 and mark or " ") .. part end
  end
  self.cache.wraps[row] = parts
  return parts
end

local function page_size(self) return self.cache.page or 20 end

local function advance(self, diff, top, sub, by)
  while by > 0 do
    local below = #wrapped(self, diff, top) - 1 - sub
    if by <= below then return top, sub + by end
    if top == #diff.rows then return top, sub + below end
    top, sub, by = top + 1, 0, by - below - 1
  end
  while by < 0 do
    if -by <= sub then return top, sub + by end
    if top == 1 then return 1, 0 end
    by = by + sub + 1
    top = top - 1
    sub = #wrapped(self, diff, top) - 1
  end
  return top, sub
end

local function is_before(top, sub, other_top, other_sub)
  return top < other_top or top == other_top and sub < other_sub
end

local function set_top(self, diff, top, sub)
  local last = #diff.rows
  local end_top, end_sub = advance(self, diff, last, #wrapped(self, diff, last) - 1, 1 - page_size(self))
  if is_before(end_top, end_sub, top, sub) then top, sub = end_top, end_sub end
  self.state.top, self.state.sub = top, sub
end

local function screen_lines(self, diff, change)
  local line, first, last, reached = 1 - self.state.sub, nil, nil, false
  for index = self.state.top, #diff.rows do
    if line > page_size(self) or index > change.last then break end
    local count = #wrapped(self, diff, index)
    if index >= change.first then first, last, reached = first or line, line + count - 1, index == change.last end
    line = line + count
  end
  if not first or last < 1 then return nil end
  return first, change.first >= self.state.top and first >= 1, reached and last <= page_size(self)
end

local function follow_scroll(self, diff)
  local at = self.state.at
  if not at or not screen_lines(self, diff, diff.changes[at]) then
    at = nil
    for index, change in ipairs(diff.changes) do
      if change.last >= self.state.top and screen_lines(self, diff, change) then at = index break end
      if change.first > self.state.top + page_size(self) then break end
    end
    self.state.at = at
  end
end

local function scroll_lines(self, by)
  local diff = current_diff(self)
  set_top(self, diff, advance(self, diff, self.state.top, self.state.sub, by))
  follow_scroll(self, diff)
end

local function show_file(self, file)
  self.state.top, self.state.sub = 1, 0
  self.state.at = file_diff(self, file).changes[1] and 1 or nil
end

local function move_cursor(self, by)
  self.state.cursor = self.state.cursor + by
  local row = current(self)
  if row.file then show_file(self, row.file) end
end

local function step_change(self, by)
  local diff = current_diff(self)
  local at = self.state.at
  if not at then return end
  local change = diff.changes[at]
  local _, starts, ends = screen_lines(self, diff, change)
  local most = math.max(1, page_size(self) - CONTEXT_LINES)
  if by > 0 and not ends then
    local top, sub = advance(self, diff, self.state.top, self.state.sub, most)
    local end_top, end_sub = advance(self, diff, change.last, #wrapped(self, diff, change.last) - 1, 1 - page_size(self))
    if is_before(end_top, end_sub, top, sub) then top, sub = end_top, end_sub end
    return set_top(self, diff, top, sub)
  elseif by < 0 and not starts then
    local top, sub = advance(self, diff, self.state.top, self.state.sub, -most)
    local start_top, start_sub = advance(self, diff, change.first, 0, -CONTEXT_LINES)
    if is_before(top, sub, start_top, start_sub) then top, sub = start_top, start_sub end
    return set_top(self, diff, top, sub)
  end
  local target = diff.changes[at + by]
  if not target then return end
  self.state.at = at + by
  local _, target_starts, target_ends = screen_lines(self, diff, target)
  if target_starts and target_ends then return end
  set_top(self, diff, advance(self, diff, target.first, 0, -CONTEXT_LINES))
end

local function draw_list(self, frame, width, height)
  local _, rows = current(self)
  local cursor = self.state.cursor
  local look, status = status_line(self)
  local head = status and 2 or 0
  if status then frame:print(1, 1, look(rex.text.truncate(status, width, "…"))) end
  local list = math.max(1, height - head)
  self.cache.head = head
  self.cache.first = clamp(self.cache.first or 1, math.max(1, cursor - list + 1), cursor)
  for offset = 0, list - 1 do
    local row = rows[self.cache.first + offset]
    if not row then break end
    local group = self.cache.review.groups[row.group]
    local count = row.file and "+" .. row.file.added .. " -" .. row.file.removed or tostring(row.count or #group.files)
    local arrow = row.file and "  " or is_open(self, row, group) and "▾ " or "▸ "
    local name = row.name or (group.critical and "! " or "") .. group.label
    local indent = ("  "):rep(row.depth) .. arrow
    local room = math.max(1, width - #count - 1)
    local text = rex.text.pad(rex.text.truncate(indent .. clean(name), room, "…"), room) .. " " .. count
    local row_look = row.key and S.dim or S.text
    if self.cache.first + offset == cursor then row_look = self.state.reading and S.unfocused or S.selected end
    frame:print(1, head + offset + 1, row_look(rex.text.truncate(text, width, "")))
  end
end

local function draw_summary(self, frame, left, width, height, group)
  local line = 1
  local function put(look, text)
    for _, part in ipairs(rex.text.wrap(text, math.min(width, READING_WIDTH))) do
      if line > height then return end
      frame:print(left, line, look(part))
      line = line + 1
    end
  end
  put(S.title, clean(group.label))
  line = line + 1
  if group.summary and group.summary ~= "" then put(S.text, clean(group.summary)) line = line + 1 end
  local look, _, detail = status_line(self)
  if detail then put(self.cache.review.status == "failed" and look or S.dim, detail) end
end

local function line_look(line)
  local mark = line:sub(1, 1)
  if mark == "+" then return S.add elseif mark == "-" then return S.del
  elseif mark == "@" then return S.hunk elseif mark == "\\" then return S.dim end
  return S.text
end

local function draw_diff(self, frame, left, width, height, diff)
  local change = self.state.reading and self.state.at and diff.changes[self.state.at]
  local line, index = 1 - self.state.sub, self.state.top
  while line <= height and diff.rows[index] do
    local row = diff.rows[index]
    local look = type(row) == "table" and S.file or line_look(self.cache.review.lines[row])
    local in_change = change and index >= change.first and index <= change.last
    for _, part in ipairs(wrapped(self, diff, index)) do
      if line > height then break end
      if line >= 1 then
        frame:print(left, line, in_change and S.bar("▌") or " ")
        frame:print(left + 1, line, look(rex.text.pad(part, width - 1)))
      end
      line = line + 1
    end
    index = index + 1
  end
end

local function change_place(self)
  if not self.state.at then return "no changes to show" end
  return "change " .. self.state.at .. "/" .. #current_diff(self).changes
end

local function draw(self, frame)
  if self.cache.failure then
    return frame:print(1, 1, S.error(rex.text.truncate(clean(self.cache.failure), frame.width, "…")))
  end
  local width, height = frame.width, math.max(1, frame.height - 1)
  local list = clamp(math.floor(width * 0.35), math.min(16, width), LIST_WIDTH)
  local left = list + 4
  local room = width - left + 1
  self.cache.list_width, self.cache.page, self.cache.diff_width = list, height, math.max(3, room)
  draw_list(self, frame, list, height)
  local row, _, group = current(self)
  if room > 0 then
    for line = 1, height do frame:print(list + 2, line, S.dim("│")) end
    if row.file and room >= 3 then
      local diff = file_diff(self, row.file)
      self.state.sub = clamp(self.state.sub, 0, #wrapped(self, diff, self.state.top) - 1)
      draw_diff(self, frame, left, room, height, diff)
    elseif not row.file then draw_summary(self, frame, left, room, height, group) end
  end
  local keys = "j/k move  h/l back/open  q/esc close"
  if self.state.reading then
    keys = change_place(self) .. "  j/k change  ↑/↓ line  ctrl+d/u page  n/p file  g/G ends  h back"
  end
  if frame.height > 1 then frame:print(1, frame.height, S.dim(rex.text.truncate(keys, width, "…"))) end
end

local function motion(action)
  return function(self)
    if self.cache.failure then return end
    action(self)
    self:redraw()
  end
end

local function in_diff(action)
  return motion(function(self) if self.state.reading then action(self) end end)
end

local function open_row(self)
  if self.state.reading then return end
  if current(self).file then self.state.reading = true else toggle(self) end
end

local function go_in(self)
  if self.state.reading then return end
  local row, _, group = current(self)
  if row.file or not is_open(self, row, group) then open_row(self) else move_cursor(self, 1) end
end

local function go_out(self)
  if self.state.reading then self.state.reading = nil return end
  local row, rows, group = current(self)
  if not row.file and is_open(self, row, group) then return toggle(self) end
  for index = self.state.cursor - 1, 1, -1 do
    if rows[index].depth < row.depth then self.state.cursor = index return end
  end
end

local function back(self)
  if self.state.reading then self.state.reading = nil self:redraw() else self:close() end
end

local function step(by, in_diff_action)
  return motion(function(self)
    if self.state.reading then in_diff_action(self, by) else move_cursor(self, by) end
  end)
end

local function page(by)
  return in_diff(function(self) scroll_lines(self, by * math.max(1, page_size(self) - 1)) end)
end

local function jump_file(by)
  return in_diff(function(self)
    local row, _, group = current(self)
    for index, file in ipairs(group.files) do
      local target = group.files[index + by]
      if file == row.file and target then
        put_cursor_on(self, target)
        return show_file(self, target)
      end
    end
  end)
end

local function go_to_end(by)
  return in_diff(function(self)
    scroll_lines(self, by * math.huge)
    local changes = #current_diff(self).changes
    if changes > 0 then self.state.at = by > 0 and changes or 1 end
  end)
end

local MOTIONS = {
  { keys = { "j" }, run = step(1, step_change), repeats = true },
  { keys = { "k" }, run = step(-1, step_change), repeats = true },
  { keys = { "down" }, run = step(1, scroll_lines), repeats = true },
  { keys = { "up" }, run = step(-1, scroll_lines), repeats = true },
  { keys = { "enter", "space" }, run = motion(open_row) },
  { keys = { "l", "right" }, run = motion(go_in) },
  { keys = { "h", "left" }, run = motion(go_out) },
  { keys = { "q", "escape" }, run = back },
  { keys = { "ctrl+d", "pagedown" }, run = page(1), repeats = true },
  { keys = { "ctrl+u", "pageup" }, run = page(-1), repeats = true },
  { keys = { "n" }, run = jump_file(1), repeats = true },
  { keys = { "p" }, run = jump_file(-1), repeats = true },
  { keys = { "g", "home" }, run = go_to_end(-1) },
  { keys = { "G", "end" }, run = go_to_end(1) },
}
local KEYS, REPEATS = {}, {}
for _, entry in ipairs(MOTIONS) do
  for _, key in ipairs(entry.keys) do
    KEYS[key] = entry.run
    if entry.repeats then REPEATS[#REPEATS + 1] = key end
  end
end

local function mouse(self, event)
  if self.cache.failure or not self.cache.list_width then return end
  local over_list = event.x <= self.cache.list_width + 1
  local row, rows = current(self)
  if event.kind == "wheel" then
    local by = event.dy or 0
    if over_list then move_cursor(self, by) self.state.reading = nil
    elseif row.file then scroll_lines(self, by * 3) end
  elseif event.kind == "press" and event.button == "left" then
    if over_list then
      local line = event.y - self.cache.head
      local target = self.cache.first + line - 1
      if line < 1 or target > #rows then return end
      self.state.reading = nil
      move_cursor(self, target - self.state.cursor)
      open_row(self)
    elseif row.file then self.state.reading = true end
  end
  self:redraw()
end

local function install_analysis(self)
  local row = current(self)
  load_analysis(self)
  self.cache.rows, self.state.open, self.state.cursor = nil, nil, 1
  if not row.file then return end
  self.state.open = "all"
  for _, other in ipairs(self.cache.review.groups) do
    for _, file in ipairs(other.files) do
      if file == row.file and other.key ~= "all" then self.state.open = other.key end
    end
  end
  for index, other in ipairs(list_rows(self)) do
    if other.depth == 0 and self.cache.review.groups[other.group].key == self.state.open then self.state.cursor = index end
  end
  put_cursor_on(self, row.file)
end

local function watch_analysis(self)
  if not is_analysing(self) then return end
  local ticks = 0
  local function tick()
    ticks = ticks + 1
    if ticks % 5 == 0 then
      local ok, analysis = pcall(function()
        return rex.json.decode(read_file(self.options.session .. "/analysis.json"))
      end)
      if ok and analysis and analysis.status ~= "pending" then install_analysis(self) end
    end
    if is_analysing(self) then self:after(0.1, tick) end
    self:redraw()
  end
  self:after(0.1, tick)
end

rex.block_type{
  name = "dev.review-changes.review", title = "Review", options = { session = "string" },
  create = function(self)
    self.state.cursor, self.state.top, self.state.sub = self.state.cursor or 1, self.state.top or 1, self.state.sub or 0
    self.state.folded = self.state.folded or {}
    local ok, result = pcall(function()
      self.cache.review = load_patch(self.options.session)
      load_analysis(self)
    end)
    if not ok then self.cache.failure = tostring(result) return end
    self:set_title("Review: " .. clean(self.cache.review.title))
    local row = current(self)
    if row.file then
      local diff = file_diff(self, row.file)
      if not diff.rows[self.state.top] or self.state.at and not diff.changes[self.state.at] then
        show_file(self, row.file)
      end
    else self.state.reading = nil end
    watch_analysis(self)
  end,
  draw = draw,
  on = { mouse = mouse },
  keys = KEYS,
  repeats = REPEATS,
  methods = {
    selection = {
      description = "Get the group and file the reviewer is on, and whether they are reading its diff.",
      run = function(self)
        if self.cache.failure then error(self.cache.failure, 0) end
        local row, _, group = current(self)
        return {
          repository = self.cache.review.root, analysis = self.cache.review.status,
          reading = self.state.reading == true, group = group.key, label = group.label,
          file = row.file and row.file.path, directory = row.key and row.name,
          top = row.file and self.state.top, wrapped_line = row.file and self.state.sub,
          change = row.file and self.state.reading and change_place(self) or nil,
        }
      end,
    },
  },
}
