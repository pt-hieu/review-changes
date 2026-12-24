local highlight = require("review_changes_block.highlight")
local changed_words = require("review_changes_block.words")

local LIST_WIDTH = 48
local READING_WIDTH = 90
local CONTEXT_LINES = 3
local LINE_LIMIT = 20000
local PAIR_LIMIT = 200
local DESCRIPTION_LIMIT = 20000
local COMMIT_LIMIT = 100
local ANALYSIS_LIMIT_SECONDS = 16 * 60
local SPINNER = { "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏" }

local function style(light, dark, more)
  local fields = more or {}
  fields.fg = { light = light, dark = dark }
  return rex.tui.style(fields)
end
local ADDED_GROUND = { light = "#dafbe1", dark = "#12311d" }
local REMOVED_GROUND = { light = "#ffebe9", dark = "#3c1618" }
local NOTE_GROUND = { light = "#fff8e1", dark = "#2b2616" }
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
  add = style("#116329", "#aff5b4", { bg = ADDED_GROUND }),
  del = style("#82071e", "#ffdcd7", { bg = REMOVED_GROUND }),
  note = style("#5c4a00", "#e6d28a", { bg = NOTE_GROUND }),
  critical_note = style("#9a3b00", "#ffb454", { bg = NOTE_GROUND, bold = true }),
  critical = style("#9a3b00", "#ffb454", { bold = true }),
}
local INKS = {
  plain = { light = "#1f2430", dark = "#d6d9e2" }, dim = { light = "#7a8194", dark = "#7d8598" },
  comment = { light = "#6a737d", dark = "#8b949e" }, string = { light = "#0a5c8a", dark = "#a5d6ff" },
  number = { light = "#0550ae", dark = "#79c0ff" }, keyword = { light = "#8250df", dark = "#d2a8ff" },
}
local GROUNDS = {
  added = ADDED_GROUND, removed = REMOVED_GROUND, match = { light = "#ffe08a", dark = "#6b5200" },
  added_word = { light = "#aceebb", dark = "#1f6f3a" }, removed_word = { light = "#ffc9c5", dark = "#7a2a2e" },
}
local GROUND_OF_MARK = { ["+"] = "added", ["-"] = "removed" }
local code_styles = {}

local function code_style(ink, ground)
  local key = ink .. " " .. (ground or "")
  code_styles[key] = code_styles[key] or rex.tui.style{ fg = INKS[ink], bg = GROUNDS[ground] }
  return code_styles[key]
end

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

local function unquote(text)
  local quoted = text:match('^"(.*)"$')
  if not quoted then return text end
  return (quoted:gsub("\\(.)(%d?%d?)", function(mark, digits)
    if mark:match("%d") then return string.char(tonumber(mark .. digits, 8)) end
    return (ESCAPES[mark] or mark) .. digits
  end))
end

local function path_in(header)
  local quoted = header:match(' ("b/.*")$')
  if quoted then return clean(unquote(quoted):sub(3)) end
  return header:match(" b/(.*)$") or header
end

local HEADER_LINES = {
  { "^index ", function(file, line) file.mark = file.mark .. " " .. line end },
  { "^new file mode ", function(file) file.status = "A" end },
  { "^deleted file mode ", function(file) file.status = "D" end },
  { "^rename from ", function(file, line) file.status, file.previous = "R", unquote(line:sub(13)) end },
  { "^copy from ", function(file, line) file.status, file.previous = "C", unquote(line:sub(11)) end },
  { "^Binary files ", function(file) file.binary = true end },
  { "^GIT binary patch$", function(file) file.binary = true end },
}

local function read_header(file, line)
  if file.binary then return end
  for _, entry in ipairs(HEADER_LINES) do
    if line:find(entry[1]) then return entry[2](file, line) end
  end
end

local function reviewed_path(session)
  local root, name = session:match("^(.*)/[^/]+/([^/]+)/*$")
  return root .. "/reviewed", root .. "/reviewed/" .. name .. ".txt"
end

local function load_reviewed(session)
  local _, path = reviewed_path(session)
  local reviewed = {}
  if not rex.fs.exists(path) then return reviewed end
  for mark in read_file(path):gmatch("[^\n]+") do reviewed[mark] = true end
  return reviewed
end

local function save_reviewed(self)
  local directory, path = reviewed_path(self.options.session)
  local marks = {}
  for mark in pairs(self.cache.reviewed) do marks[#marks + 1] = mark .. "\n" end
  table.sort(marks)
  if not rex.fs.exists(directory) then rex.fs.mkdir(directory) end
  local saved, reason = rex.fs.write(path, table.concat(marks))
  if not saved then self.cache.notice = "Reviewed marks not saved: " .. clean(tostring(reason)) end
end

local function load_patch(dir)
  local lines, files = {}, {}
  for line in (read_file(dir .. "/patch.diff")):gmatch("([^\n]*)\n?") do
    local at = #lines + 1
    lines[at] = line
    if line:sub(1, 11) == "diff --git " then
      if files[#files] then files[#files].last = at - 1 end
      files[#files + 1] = { first = at, path = path_in(line), mark = line, status = "M", added = 0, removed = 0 }
    elseif files[#files] then
      local file, mark = files[#files], line:sub(1, 1)
      if line:sub(1, 3) == "@@ " then file.in_hunk = true
      elseif file.in_hunk and mark == "+" then file.added = file.added + 1
      elseif file.in_hunk and mark == "-" then file.removed = file.removed + 1
      elseif not file.in_hunk then read_header(file, line) end
    end
  end
  while lines[#lines] == "" do lines[#lines] = nil end
  if files[#files] then files[#files].last = #lines end
  local session = assert(rex.json.decode(read_file(dir .. "/review.json")))
  return { title = session.title, root = session.repository.root, session = session, lines = lines, files = files }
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

local function add_notes(file_notes, line_notes, files)
  for _, list in ipairs({ file_notes or {}, line_notes or {} }) do
    for _, note in ipairs(list) do
      local file = files[note.fileIndex + 1]
      if file then
        file.critical = file.critical or note.critical == true
        file.notes[#file.notes + 1] = {
          kind = "note", text = note.text, critical = note.critical == true, line = note.line, side = note.side, file = file,
        }
      end
    end
  end
end

local function note_targets(groups)
  local targets = {}
  for index = 2, #groups do
    if groups[index].critical then targets[#targets + 1] = { group = index, position = 0, critical = true } end
    for position, file in ipairs(groups[index].files) do
      for _, note in ipairs(file.notes) do
        targets[#targets + 1] = { group = index, position = position, file = file, note = note, critical = note.critical }
      end
    end
  end
  return targets
end

local function load_analysis(self)
  local review = self.cache.review
  local analysis = assert(rex.json.decode(read_file(self.options.session .. "/analysis.json")))
  review.status, review.failure, review.started_at = analysis.status, analysis.error, analysis.analysisStartedAt
  review.groups = { { key = "all", label = "All files", files = review.files, summary = analysis.overallSummary } }
  for _, file in ipairs(review.files) do file.notes, file.critical, file.diff, file.owner = {}, false, nil, nil end
  for index, group in ipairs(analysis.groups) do
    local members = {}
    for _, file_index in ipairs(group.fileIndexes) do members[#members + 1] = review.files[file_index + 1] end
    table.sort(members, function(a, b) return a.path < b.path end)
    for position, file in ipairs(members) do file.owner, file.position = index + 1, position end
    add_notes(group.fileNotes, group.lineNotes, review.files)
    review.groups[index + 1] = {
      key = group.key, label = group.label, category = group.category, summary = group.summary,
      visual = group.visual, files = members, critical = group.critical == true,
    }
  end
  for _, file in ipairs(review.files) do
    table.sort(file.notes, function(a, b) return (a.line or 0) < (b.line or 0) end)
  end
  review.targets = note_targets(review.groups)
  self.cache.wraps, self.cache.text = {}, nil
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
  local root = { children = {}, files = {} }
  local stack, previous = { root }, {}
  for _, file in ipairs(files) do
    local directories = {}
    for name in file.path:gmatch("([^/]+)/") do directories[#directories + 1] = name end
    local common = 0
    while directories[common + 1] and directories[common + 1] == previous[common + 1] do common = common + 1 end
    while #stack > common + 1 do stack[#stack] = nil end
    for depth = common + 1, #directories do
      local node = { name = directories[depth], children = {}, files = {} }
      table.insert(stack[#stack].children, node)
      stack[#stack + 1] = node
    end
    table.insert(stack[#stack].children, { file = file, name = file.path:match("[^/]+$") or file.path })
    for _, node in ipairs(stack) do node.files[#node.files + 1] = file end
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
  rows[#rows + 1] = { group = index, depth = depth, name = name .. "/", key = key, files = inner.files }
  if folded[key] then return end
  for _, child in ipairs(inner.children) do add_tree_rows(rows, index, child, depth + 1, key, folded) end
end

local function matcher(query)
  local terms = {}
  for term in query:gmatch("%S+") do terms[#terms + 1] = { text = term, exact = term:find("%u") ~= nil } end
  return function(path)
    local lower = path:lower()
    for _, term in ipairs(terms) do
      if not (term.exact and path or lower):find(term.text, 1, true) then return false end
    end
    return true
  end
end

local function is_reviewed(self, file) return self.cache.reviewed[file.mark] == true end

local function visible_files(self, group)
  if not self.state.filter and not self.state.hiding then return group.files end
  local matches = matcher(self.state.filter or "")
  local files = {}
  for _, file in ipairs(group.files) do
    local is_hidden = self.state.hiding and is_reviewed(self, file) and file ~= self.cache.pinned
    if not is_hidden and matches(file.path) then files[#files + 1] = file end
  end
  return files
end

local function list_rows(self)
  if self.cache.rows then return self.cache.rows end
  local rows = {}
  for index, group in ipairs(self.cache.review.groups) do
    local files = visible_files(self, group)
    if index == 1 or #files > 0 then
      rows[#rows + 1] = { group = index, depth = 0, files = files }
      if group.key == self.state.open then
        for _, child in ipairs(build_tree(files).children) do
          add_tree_rows(rows, index, child, 1, group.key, self.state.folded)
        end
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

local function notes_by_line(self, file)
  local at_top, by_line = {}, { additions = {}, deletions = {} }
  if self.state.notes_hidden then return at_top, by_line end
  for _, note in ipairs(file.notes) do
    local lines = by_line[note.side]
    if note.line and lines then
      lines[note.line] = lines[note.line] or {}
      table.insert(lines[note.line], note)
    else at_top[#at_top + 1] = note end
  end
  return at_top, by_line
end

local function file_diff(self, file)
  if file.diff then return file.diff end
  local lines = self.cache.review.lines
  local diff = { file = file, rows = { { kind = "header", file = file } }, changes = {}, numbers = {}, removed = {}, note_rows = {}, placed = {}, paints = {} }
  local at_top, by_line = notes_by_line(self, file)
  local in_hunk, change, old, new, highest = false, nil, 0, 0, 0

  local function add_note(note)
    diff.rows[#diff.rows + 1] = note
    diff.note_rows[note] = #diff.rows
  end
  local function add_line_notes(side, number)
    for _, note in ipairs(by_line[side][number] or {}) do
      add_note(note)
      diff.placed[note] = true
    end
    by_line[side][number] = nil
  end
  local function add_info(text) diff.rows[#diff.rows + 1] = { kind = "info", text = text } end

  if file.previous then add_info((file.status == "C" and "copied from " or "renamed from ") .. clean(file.previous)) end
  if file.binary then add_info("Binary file, no text to show") end
  for _, note in ipairs(at_top) do add_note(note) end
  for number = file.first + 1, file.last do
    local mark = lines[number]:sub(1, 1)
    in_hunk = in_hunk or lines[number]:sub(1, 3) == "@@ "
    if in_hunk then
      diff.rows[#diff.rows + 1] = number
      local row = #diff.rows
      if mark == "@" then
        local old_start, new_start = lines[number]:match("^@@ %-(%d+)[,%d]* %+(%d+)")
        old, new = tonumber(old_start) or 0, tonumber(new_start) or 0
      elseif mark == "+" then
        diff.numbers[row] = new
        add_line_notes("additions", new)
        new = new + 1
      elseif mark == "-" then
        diff.numbers[row], diff.removed[row] = old, true
        add_line_notes("deletions", old)
        old = old + 1
      elseif mark ~= "\\" then
        diff.numbers[row] = new
        add_line_notes("additions", new)
        add_line_notes("deletions", old)
        old, new = old + 1, new + 1
      end
      highest = math.max(highest, old, new)
      if mark == "+" or mark == "-" then
        if not change then
          change = { first = row }
          diff.changes[#diff.changes + 1] = change
        end
        change.last = #diff.rows
      elseif mark ~= "\\" then change = nil end
    end
  end
  if not in_hunk and not file.binary then add_info("No text changes") end
  for _, note in ipairs(file.notes) do
    if not self.state.notes_hidden and not diff.note_rows[note] then add_note(note) end
  end
  diff.gutter = math.max(3, #tostring(highest))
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

local function plain_markdown(text)
  return (text:gsub("%*%*", ""):gsub("`", ""):gsub("%[([^%]]*)%]%(([^)]*)%)", "%1 (%2)"))
end

local function wrap_words(text, width)
  local parts = {}
  for line in (plain_markdown(text):gsub("\r", "") .. "\n"):gmatch("(.-)\n") do
    for _, part in ipairs(rex.text.wrap(clean(line), width)) do parts[#parts + 1] = part end
  end
  return parts
end

local ROW_PARTS = {
  header = function(row, width)
    local file = row.file
    local parts = wrap_columns(clean(file.path) .. "  +" .. file.added .. " -" .. file.removed, width)
    for at, part in ipairs(parts) do parts[at] = " " .. part end
    return parts
  end,
  info = function(row, width)
    local parts = wrap_columns(row.text, width)
    for at, part in ipairs(parts) do parts[at] = " " .. part end
    return parts
  end,
  note = function(row, width, is_shown_at_line)
    local place = row.line and not is_shown_at_line and "line " .. row.line .. ": " or ""
    local label = row.critical and "! look closely: " or "· "
    local parts = wrap_words(label .. place .. row.text, math.max(1, math.min(width, READING_WIDTH) - 2))
    for at, part in ipairs(parts) do parts[at] = (at == 1 and " " or "   ") .. part end
    return parts
  end,
}

local function wrapped(self, diff, index)
  local width = math.max(1, (self.cache.diff_width or 80) - 2)
  if self.cache.wrap_width ~= width then self.cache.wraps, self.cache.wrap_width = {}, width end
  local row = diff.rows[index]
  local parts = self.cache.wraps[row]
  if parts then return parts end
  if type(row) == "table" then
    parts = ROW_PARTS[row.kind](row, width, diff.placed[row])
  else
    local text = line_text(self.cache.review.lines[row])
    if text:find("^[-+ ]") then text = text:sub(2) end
    parts = wrap_columns(text, math.max(1, width - diff.gutter - 1))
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
  self.state.top, self.state.sub, self.state.match, self.state.noted = 1, 0, nil, nil
  self.state.at = file_diff(self, file).changes[1] and 1 or nil
end

local function reveal(self, diff, index)
  local _, starts, ends = screen_lines(self, diff, { first = index, last = index })
  if not (starts and ends) then set_top(self, diff, advance(self, diff, index, 0, -CONTEXT_LINES)) end
end

local function find_in(text, query)
  local ranges, at = {}, 1
  if not query:find("%u") then text = text:lower() end
  while true do
    local from, to = text:find(query, at, true)
    if not from then return ranges end
    ranges[#ranges + 1] = { from = from, to = to, value = true }
    at = to + 1
  end
end

local function search_matches(self, diff)
  local query = self.state.query
  if diff.query == query then return diff.matches end
  local lines, matches = self.cache.review.lines, {}
  for index, row in ipairs(diff.rows) do
    if diff.numbers[index] and find_in(lines[row]:sub(2), query)[1] then matches[#matches + 1] = index end
  end
  diff.query, diff.matches = query, matches
  return matches
end

local function step_match(self, by)
  local diff = current_diff(self)
  local matches = search_matches(self, diff)
  local match = self.state.match
  local anchor = match and screen_lines(self, diff, { first = match, last = match }) and match
    or by > 0 and self.state.top - 1 or self.state.top
  local target
  for _, index in ipairs(matches) do
    if by > 0 and index > anchor then target = index break end
    if by < 0 and index < anchor then target = index end
  end
  if not target then return end
  self.state.match = target
  reveal(self, diff, target)
end

local function move_cursor(self, by)
  self.state.cursor = self.state.cursor + by
  local row = current(self)
  if row.file then show_file(self, row.file) end
end

local function step_change(self, by)
  if self.state.query then return step_match(self, by) end
  local diff = current_diff(self)
  self.state.noted = nil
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

local function count_reviewed(self, files)
  local count = 0
  for _, file in ipairs(files) do if is_reviewed(self, file) then count = count + 1 end end
  return count
end

local function narrowing(self)
  local parts = {}
  if self.state.filter then parts[1] = "Filter: " .. clean(self.state.filter) end
  if self.state.hiding then parts[#parts + 1] = "Reviewed hidden" end
  return parts[1] and table.concat(parts, " · ")
end

local function row_parts(self, row, group)
  if row.file then
    local mark = is_reviewed(self, row.file) and "✓ " or row.file.critical and "! " or "  "
    return mark, row.name, "+" .. row.file.added .. " -" .. row.file.removed .. " " .. row.file.status
  end
  local reviewed, total = count_reviewed(self, row.files), #row.files
  local count = reviewed == 0 and tostring(total) or reviewed == total and "✓ " .. total or reviewed .. "/" .. total
  local name = row.name or (group.critical and "! " or "") .. group.label
  return is_open(self, row, group) and "▾ " or "▸ ", name, count
end

local function row_style(self, row, group)
  if row.file and is_reviewed(self, row.file) then return S.dim end
  if row.file and row.file.critical or row.depth == 0 and group.critical then return S.critical end
  return row.key and S.dim or S.text
end

local function draw_list(self, frame, width, height)
  local _, rows = current(self)
  local cursor = self.state.cursor
  local look, status = status_line(self)
  local head = 0
  if status then
    frame:print(1, 1, look(rex.text.truncate(status, width, "…")))
    head = 2
  end
  local narrowed = narrowing(self)
  if narrowed then
    frame:print(1, head + 1, S.hunk(rex.text.truncate(narrowed, width, "…")))
    head = head + 1
  end
  local list = math.max(1, height - head)
  self.cache.head = head
  self.cache.first = clamp(self.cache.first or 1, math.max(1, cursor - list + 1), cursor)
  for offset = 0, list - 1 do
    local row = rows[self.cache.first + offset]
    if not row then break end
    local group = self.cache.review.groups[row.group]
    local mark, name, count = row_parts(self, row, group)
    local room = math.max(1, width - rex.text.width(count) - 1)
    local text = rex.text.pad(rex.text.truncate(("  "):rep(row.depth) .. mark .. clean(name), room, "…"), room) .. " " .. count
    local look_of_row = row_style(self, row, group)
    if self.cache.first + offset == cursor then look_of_row = self.state.reading and S.unfocused or S.selected end
    frame:print(1, head + offset + 1, look_of_row(rex.text.truncate(text, width, "")))
  end
end

local CHANGE_LOOKS = { added = { "+ ", S.add }, removed = { "- ", S.del }, unchanged = { "  ", S.text } }

local function page_writer(width)
  local lines = {}
  local function put(look, text, target)
    for _, part in ipairs(wrap_words(text, math.min(width, READING_WIDTH))) do
      lines[#lines + 1] = { look = look, text = part, target = target }
    end
  end
  local function gap() lines[#lines + 1] = { look = S.text, text = "" } end
  return lines, put, gap
end

local function write_visual(self, group, index, lines, put, gap)
  local visual = group.visual
  if not visual then return end
  put(S.title, visual.caption)
  for _, line in ipairs(visual.lines) do
    local mark, look = unpack(CHANGE_LOOKS[line.change] or CHANGE_LOOKS.unchanged)
    local anchor = line.anchor
    local file = anchor and self.cache.review.files[anchor.fileIndex + 1]
    local target = file and { group = file.owner or index, file = file, line = anchor.line, side = anchor.side or "additions" }
    local text = mark .. ("  "):rep(math.min(line.depth, 12)) .. clean(line.text) .. (target and " →" or "")
    lines[#lines + 1] = { look = look, text = text, target = target }
  end
  gap()
end

local function write_notes(self, index, put, gap)
  local has_title = false
  for _, target in ipairs(self.cache.review.targets) do
    local note = target.note
    if target.group == index and note then
      if not has_title then put(S.title, "Notes") has_title = true end
      local place = note.file.path .. (note.line and ":" .. note.line or "")
      put(note.critical and S.critical or S.dim, (note.critical and "! " or "") .. place, target)
      put(S.text, note.text, target)
      gap()
    end
  end
end

local function write_session(self, put, gap)
  local review = self.cache.review
  local session = review.session
  if session.description and session.description ~= "" then
    put(S.title, "Description")
    put(S.text, session.description:sub(1, DESCRIPTION_LIMIT))
    gap()
  end
  local commits = session.commits or {}
  if #commits == 0 then return end
  put(S.title, "Commits (" .. #commits .. ")")
  for index = 1, math.min(#commits, COMMIT_LIMIT) do
    local commit = commits[index]
    put(S.text, commit.sha:sub(1, 7) .. " " .. commit.subject .. " (" .. commit.author .. ")")
  end
  if #commits > COMMIT_LIMIT then put(S.dim, (#commits - COMMIT_LIMIT) .. " more commits") end
end

local function overview_line(self)
  local review = self.cache.review
  local added, removed = 0, 0
  for _, file in ipairs(review.files) do added, removed = added + file.added, removed + file.removed end
  return ("%s · %d files +%d -%d"):format(review.session.target.label, #review.files, added, removed)
end

local function summary_lines(self, width, group, index)
  local lines, put, gap = page_writer(width)
  if index == 1 then
    put(S.title, self.cache.review.title)
    put(S.dim, overview_line(self))
  else
    put(group.critical and S.critical or S.title, (group.critical and "! " or "") .. group.label)
    put(S.dim, group.category .. " · " .. #group.files .. (#group.files == 1 and " file" or " files"))
  end
  gap()
  if group.summary and group.summary ~= "" then
    put(S.text, group.summary)
    gap()
  end
  local look, _, detail = status_line(self)
  if detail then
    put(self.cache.review.status == "failed" and look or S.dim, detail)
    gap()
  end
  if index == 1 then write_session(self, put, gap)
  else
    write_visual(self, group, index, lines, put, gap)
    write_notes(self, index, put, gap)
  end
  return lines
end

local function draw_page(self, frame, left, height, lines, key)
  if self.cache.page_key ~= key then self.cache.page_key, self.cache.scroll = key, 0 end
  self.cache.page_lines = lines
  self.cache.scroll = clamp(self.cache.scroll, 0, math.max(0, #lines - height))
  for line = 1, height do
    local entry = lines[line + self.cache.scroll]
    if not entry then return end
    frame:print(left, line, entry.look(rex.text.truncate(entry.text, self.cache.diff_width, "…")))
  end
end

local function draw_summary(self, frame, left, width, height, group, index)
  local key = table.concat({ group.key, width, self.cache.review.status, tostring(is_analysing(self)) }, " ")
  if not self.cache.text or self.cache.text.key ~= key then
    self.cache.text = { key = key, lines = summary_lines(self, width, group, index) }
  end
  draw_page(self, frame, left, height, self.cache.text.lines, group.key)
end

local function partner_of(lines, number)
  local mark = lines[number]:sub(1, 1)
  local function mark_at(at) return lines[at] and lines[at]:sub(1, 1) end
  local first = number
  while mark_at(first - 1) == mark do
    first = first - 1
    if number - first > PAIR_LIMIT then return nil end
  end
  local at, wanted = nil, mark == "-" and "+" or "-"
  if mark == "-" then
    at = number
    while mark_at(at) == "-" do at = at + 1 end
    if mark_at(at) == "\\" then at = at + 1 end
  else
    local last = mark_at(first - 1) == "\\" and first - 2 or first - 1
    at = last
    while mark_at(at) == "-" do at = at - 1 end
    at = at + 1
  end
  for step = 0, number - first do if mark_at(at + step) ~= wanted then return nil end end
  return at + number - first
end

local function paint_of(self, diff, index)
  local paint = diff.paints[index]
  if paint then return paint end
  local lines, number = self.cache.review.lines, diff.rows[index]
  local mark, text = lines[number]:sub(1, 1), line_text(lines[number]):sub(2)
  paint = { tokens = highlight(text, diff.file.path), words = {} }
  local partner = GROUND_OF_MARK[mark] and partner_of(lines, number)
  if partner then
    local other = line_text(lines[partner]):sub(2)
    if mark == "-" then paint.words = changed_words(text, other)
    else
      local _, words = changed_words(other, text)
      paint.words = words
    end
  end
  diff.paints[index] = paint
  return paint
end

local function range_at(ranges, at)
  for _, range in ipairs(ranges) do
    if at < range.from then return nil, range.from - 1 end
    if at <= range.to then return range.value, range.to end
  end
  return nil, math.huge
end

local function draw_code(frame, x, y, part, from, layers, ground)
  local at = 1
  while at <= #part do
    local token, token_end = range_at(layers.tokens, from + at - 1)
    local word, word_end = range_at(layers.words, from + at - 1)
    local match, match_end = range_at(layers.matches, from + at - 1)
    local stop = math.min(#part, math.min(token_end, word_end, match_end) - from + 1)
    local piece = part:sub(at, stop)
    local piece_ground = match and "match" or word and ground and ground .. "_word" or ground
    frame:print(x, y, code_style(token or "plain", piece_ground)(piece))
    x, at = x + rex.text.width(piece), stop + 1
  end
end

local function marked_rows(self, diff)
  if not self.state.reading then return nil end
  if self.state.query then return self.state.match, self.state.match end
  if self.state.noted then return self.state.noted, self.state.noted end
  local change = self.state.at and diff.changes[self.state.at]
  if change then return change.first, change.last end
end

local ROW_LOOKS = {
  header = function() return S.file end,
  info = function() return S.dim end,
  note = function(row) return row.critical and S.critical_note or S.note end,
}

local function patch_row_drawer(self, frame, left, width, diff, index)
  local line = self.cache.review.lines[diff.rows[index]]
  local mark = line:sub(1, 1)
  if mark == "@" or mark == "\\" then
    local look = mark == "@" and S.hunk or S.dim
    return function(y, part) frame:print(left + 1, y, look((" "):rep(diff.gutter + 2) .. part)) end
  end
  local ground = GROUND_OF_MARK[mark]
  local paint = paint_of(self, diff, index)
  local layers = { tokens = paint.tokens, words = paint.words, matches = {} }
  if self.state.query then layers.matches = find_in(line_text(line):sub(2), self.state.query) end
  local from = 1
  return function(y, part, is_first)
    if y < 1 then
      from = from + #part
      return
    end
    local number = is_first and tostring(diff.numbers[index]) or ""
    local gutter = (" "):rep(diff.gutter - #number) .. number .. " "
    local edge = gutter .. (is_first and mark ~= "" and mark or " ")
    frame:print(left + 1, y, code_style("dim", ground)(rex.text.pad(edge, width - 1)))
    draw_code(frame, left + diff.gutter + 3, y, part, from, layers, ground)
    from = from + #part
  end
end

local function table_row_drawer(frame, left, width, row)
  local look = ROW_LOOKS[row.kind](row)
  return function(y, part) frame:print(left + 1, y, look(rex.text.pad(part, width - 1))) end
end

local function draw_diff(self, frame, left, width, height, diff)
  local first, last = marked_rows(self, diff)
  local line, index = 1 - self.state.sub, self.state.top
  while line <= height and diff.rows[index] do
    local row = diff.rows[index]
    local is_marked = first and index >= first and index <= last
    local draw_part = type(row) == "table" and table_row_drawer(frame, left, width, row)
      or patch_row_drawer(self, frame, left, width, diff, index)
    for at, part in ipairs(wrapped(self, diff, index)) do
      if line > height then break end
      if line >= 1 then frame:print(left, line, is_marked and S.bar("▌") or " ") end
      draw_part(line, part, at == 1)
      line = line + 1
    end
    index = index + 1
  end
end

local function change_place(self)
  local diff = current_diff(self)
  if self.state.query then
    local matches = search_matches(self, diff)
    local place = 0
    for index, row in ipairs(matches) do if row == self.state.match then place = index end end
    return ("“%s” match %d/%d"):format(clean(self.state.query), place, #matches)
  end
  if not self.state.at then return "no changes to show" end
  return "change " .. self.state.at .. "/" .. #diff.changes
end

local function footer(self)
  if self.cache.notice then return self.cache.notice end
  if not self.state.reading then return "j/k move  h/l back/open  r reviewed  / filter  ? help  q/esc close" end
  local what = self.state.query and "j/k match  esc clear search" or "j/k change  n/p file  r reviewed  / search  ? help  h back"
  return change_place(self) .. "  " .. what
end

local help_lines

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
  self.cache.page_lines = nil
  if room > 0 then
    for line = 1, height do frame:print(list + 2, line, S.dim("│")) end
    if self.cache.is_helping then draw_page(self, frame, left, height, help_lines(room), "help")
    elseif row.file and room >= 3 then
      local diff = file_diff(self, row.file)
      self.state.sub = clamp(self.state.sub, 0, #wrapped(self, diff, self.state.top) - 1)
      draw_diff(self, frame, left, room, height, diff)
    elseif not row.file then draw_summary(self, frame, left, room, height, group, row.group) end
  end
  if frame.height > 1 then frame:print(1, frame.height, S.dim(rex.text.truncate(footer(self), width, "…"))) end
end

local function motion(action)
  return function(self)
    if self.cache.failure then return end
    self.cache.notice, self.cache.is_helping = nil, false
    action(self)
    self:redraw()
  end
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

local function relist(self, file)
  self.cache.rows = nil
  if file then put_cursor_on(self, file) end
  if not current(self).file then self.state.reading = nil end
end

local function clear_search(self)
  self.state.query, self.state.match = nil, nil
  local diff = current_diff(self)
  if self.state.at and not screen_lines(self, diff, diff.changes[self.state.at]) then follow_scroll(self, diff) end
end

local function back(self)
  local was_helping = self.cache.is_helping
  self.cache.notice, self.cache.is_helping = nil, false
  if self.cache.failure then return self:close() end
  if not was_helping then
    if self.state.reading then
      if self.state.query then clear_search(self) else self.state.reading = nil end
    elseif self.state.filter then
      self.state.filter = nil
      relist(self, current(self).file)
    else return self:close() end
  end
  self:redraw()
end

local function step(by, in_diff_action)
  return motion(function(self)
    if self.state.reading then in_diff_action(self, by) else move_cursor(self, by) end
  end)
end

local function scroll_right(self, by)
  if self.cache.page_lines then self.cache.scroll = math.max(0, self.cache.scroll + by)
  elseif current(self).file then scroll_lines(self, by) end
end

local function page(by)
  return motion(function(self) scroll_right(self, by * math.max(1, page_size(self) - 1)) end)
end

local function jump_file(by)
  return motion(function(self)
    local row, _, group = current(self)
    if not row.file then return move_cursor(self, by) end
    local files = visible_files(self, group)
    for index, file in ipairs(files) do
      if file == row.file and files[index + by] then
        put_cursor_on(self, files[index + by])
        return show_file(self, files[index + by])
      end
    end
  end)
end

local function go_to_end(by)
  return motion(function(self)
    if not self.state.reading then return move_cursor(self, by * #list_rows(self)) end
    scroll_lines(self, by * math.huge)
    self.state.match, self.state.noted = nil, nil
    local changes = #current_diff(self).changes
    if changes > 0 then self.state.at = by > 0 and changes or 1 end
  end)
end

local function show_group(self, index)
  local key = self.cache.review.groups[index].key
  self.state.open, self.cache.rows = key, nil
  local shown = false
  for at, row in ipairs(list_rows(self)) do
    if row.group == index and row.depth == 0 then self.state.cursor, shown = at, true end
  end
  return shown
end

local function show_everywhere(self, index, file)
  self.cache.pinned = file
  local is_filtered = self.state.filter and file and not matcher(self.state.filter)(file.path)
  if is_filtered or not show_group(self, index) then
    self.state.filter = nil
    self.state.hiding = file and self.state.hiding
    show_group(self, index)
  end
  if file then
    put_cursor_on(self, file)
    show_file(self, file)
  end
end

local function row_of_target(diff, target)
  if target.note then return diff.note_rows[target.note] end
  if not target.line then return nil end
  for index, number in pairs(diff.numbers) do
    local is_removed = diff.removed[index] == true
    if number == target.line and is_removed == (target.side == "deletions") then return index end
  end
end

local function go_to(self, target)
  show_everywhere(self, target.group, target.file)
  self.state.reading = target.file and true or nil
  if not target.file then return end
  local diff = current_diff(self)
  local index = row_of_target(diff, target)
  if not index then return end
  self.state.query, self.state.noted = nil, index
  reveal(self, diff, index)
  for at, change in ipairs(diff.changes) do
    if change.last >= index then self.state.at = at break end
  end
end

local function order_here(self, by)
  local row = current(self)
  local file = row.file
  if not file then return { row.group, 0, 0 } end
  if not self.state.reading then return { file.owner or row.group, file.position or 0, 0 } end
  local noted = self.state.noted
  local line = noted and screen_lines(self, current_diff(self), { first = noted, last = noted }) and noted
    or by > 0 and self.state.top - 1 or self.state.top
  return { file.owner or row.group, file.position or 0, line }
end

local function compare_orders(a, b)
  for index = 1, 3 do if a[index] ~= b[index] then return a[index] < b[index] and -1 or 1 end end
  return 0
end

local function jump_note(by, only_critical)
  return motion(function(self)
    local here, found = order_here(self, by), nil
    local function order_of(target)
      local is_here = target.group == here[1] and target.position == here[2]
      local line = target.note and (is_here and file_diff(self, target.file).note_rows[target.note] or 1) or 0
      return { target.group, target.position, line }
    end
    if self.state.notes_hidden then
      self.state.notes_hidden = nil
      for _, file in ipairs(self.cache.review.files) do file.diff = nil end
    end
    for _, target in ipairs(self.cache.review.targets) do
      if target.critical or not only_critical then
        local order = compare_orders(order_of(target), here)
        if by > 0 and order > 0 then found = target break end
        if by < 0 and order < 0 then found = target end
      end
    end
    if found then return go_to(self, found) end
    self.cache.notice = ("No %s %s"):format(by > 0 and "later" or "earlier", only_critical and "spot to look at closely" or "note")
  end)
end

local function keep_place(self, file, change)
  local old, top = file.diff, self.state.top
  change()
  file.diff = nil
  self.state.noted, self.state.match = nil, nil
  if not old or top == 1 then return end
  while old.rows[top] and type(old.rows[top]) ~= "number" do top = top + 1 end
  for index, row in ipairs(file_diff(self, file).rows) do
    if row == old.rows[top] then
      if top ~= self.state.top then self.state.sub = 0 end
      self.state.top = index
      return
    end
  end
  self.state.top, self.state.sub = 1, 0
end

local function toggle_notes(self)
  local file = current(self).file
  local function change()
    self.state.notes_hidden = not self.state.notes_hidden or nil
    for _, other in ipairs(self.cache.review.files) do other.diff = nil end
  end
  if file then keep_place(self, file, change) else change() end
  self.cache.notice = self.state.notes_hidden and "Notes hidden" or "Notes shown"
end

local function toggle_reviewed(self)
  local row = current(self)
  local files = row.file and { row.file } or row.files
  local mark = count_reviewed(self, files) < #files or nil
  for _, file in ipairs(files) do self.cache.reviewed[file.mark] = mark end
  save_reviewed(self)
  self.cache.pinned = row.file
  if self.state.hiding then relist(self, row.file) end
end

local function toggle_hiding(self)
  local file = current(self).file
  self.state.hiding = not self.state.hiding or nil
  self.cache.pinned = self.state.reading and file or nil
  relist(self, file)
end

local function jump_unreviewed(self)
  local row, _, group = current(self)
  local candidates, start = {}, 0
  local function add(index, files)
    for _, file in ipairs(files) do
      candidates[#candidates + 1] = { index, file }
      if file == row.file and index == row.group then start = #candidates end
    end
  end
  add(row.group, group.files)
  for step = 1, #self.cache.review.groups - 1 do
    local index = (row.group + step - 1) % #self.cache.review.groups + 1
    add(index, self.cache.review.groups[index].files)
  end
  for step = 1, #candidates do
    local index, file = unpack(candidates[(start + step - 1) % #candidates + 1])
    if not is_reviewed(self, file) then return show_everywhere(self, index, file) end
  end
  self.cache.notice = "Everything is reviewed"
end

local function ask(self, title, text)
  local answer = self:input{ title = title, text = text }
  if not answer then return nil, true end
  answer = answer:gsub("^%s+", ""):gsub("%s+$", "")
  return answer ~= "" and answer or nil
end

local function filter_files(self)
  local filter, is_cancelled = ask(self, "Show files whose path has", self.state.filter)
  if is_cancelled then return end
  local file = current(self).file
  self.state.filter = filter
  self.cache.rows = nil
  if not filter then return relist(self, file) end
  local is_open_group_empty = true
  for _, row in ipairs(list_rows(self)) do if row.depth > 0 then is_open_group_empty = false end end
  if is_open_group_empty then self.state.open, self.cache.rows = "all", nil end
  local first
  for index, row in ipairs(list_rows(self)) do
    if row.file and (not first or row.file == file) then first = index end
  end
  self.state.cursor = first or 1
  if first then show_file(self, list_rows(self)[first].file)
  else self.cache.notice = "No file matches " .. clean(filter) end
end

local function search_diff(self)
  local query, is_cancelled = ask(self, "Search this diff for", self.state.query)
  if is_cancelled or not current(self).file then return end
  if not query then return clear_search(self) end
  local diff = current_diff(self)
  self.state.query, self.state.match, self.state.noted = query, nil, nil
  if #search_matches(self, diff) == 0 then
    clear_search(self)
    self.cache.notice = "No match for " .. clean(query)
    return
  end
  step_match(self, 1)
  if not self.state.match then step_match(self, -1) end
end

local function find(self)
  if self.state.reading then search_diff(self) else filter_files(self) end
end

local function toggle_help(self)
  self.cache.is_helping = not self.cache.is_helping
  self.cache.notice = nil
  self:redraw()
end

local MOTIONS = {
  { keys = { "j" }, does = "next row; in a diff, next change or search match", run = step(1, step_change), repeats = true },
  { keys = { "k" }, does = "previous row; in a diff, previous change or match", run = step(-1, step_change), repeats = true },
  { keys = { "down" }, does = "next row; in a diff, one line down", run = step(1, scroll_lines), repeats = true },
  { keys = { "up" }, does = "previous row; in a diff, one line up", run = step(-1, scroll_lines), repeats = true },
  { keys = { "enter", "space" }, does = "open the group, folder or file", run = motion(open_row) },
  { keys = { "l", "right" }, does = "open, or go in", run = motion(go_in) },
  { keys = { "h", "left" }, does = "go back, or close the group or folder", run = motion(go_out) },
  { keys = { "q", "escape" }, does = "go back, clear a search or filter, then close the pane", run = back },
  { keys = { "ctrl+d", "pagedown" }, does = "scroll the right side down", run = page(1), repeats = true },
  { keys = { "ctrl+u", "pageup" }, does = "scroll the right side up", run = page(-1), repeats = true },
  { keys = { "n" }, does = "next file", run = jump_file(1), repeats = true },
  { keys = { "p" }, does = "previous file", run = jump_file(-1), repeats = true },
  { keys = { "g", "home" }, does = "first", run = go_to_end(-1) },
  { keys = { "G", "end" }, does = "last", run = go_to_end(1) },
  { keys = { "c" }, does = "next spot to look at closely", run = jump_note(1, true), repeats = true },
  { keys = { "C" }, does = "previous spot to look at closely", run = jump_note(-1, true), repeats = true },
  { keys = { "m" }, does = "next note", run = jump_note(1, false), repeats = true },
  { keys = { "M" }, does = "previous note", run = jump_note(-1, false), repeats = true },
  { keys = { "i" }, does = "show or hide notes in diffs", run = motion(toggle_notes) },
  { keys = { "r" }, does = "mark the file, folder or group reviewed, or not", run = motion(toggle_reviewed) },
  { keys = { "u" }, does = "next file not reviewed", run = motion(jump_unreviewed), repeats = true },
  { keys = { "R" }, does = "show or hide reviewed files", run = motion(toggle_hiding) },
  { keys = { "/" }, does = "filter the files; in a diff, search it", run = motion(find) },
  { keys = { "?" }, does = "show or hide this help", run = toggle_help },
}

help_lines = function(width)
  local lines, put, gap = page_writer(width)
  put(S.title, "Keys")
  gap()
  for _, entry in ipairs(MOTIONS) do put(S.text, rex.text.pad(table.concat(entry.keys, " "), 18) .. entry.does) end
  gap()
  put(S.dim, "✓ reviewed   ! look closely   A added   M modified   D deleted   R renamed   C copied")
  return lines
end

local KEYS, REPEATS = {}, {}
for _, entry in ipairs(MOTIONS) do
  for _, key in ipairs(entry.keys) do
    KEYS[key] = entry.run
    if entry.repeats then REPEATS[#REPEATS + 1] = key end
  end
end

local function press(self, event, row, rows)
  if event.x <= self.cache.list_width + 1 then
    local line = event.y - self.cache.head
    local target = self.cache.first + line - 1
    if line < 1 or target > #rows then return end
    self.state.reading = nil
    move_cursor(self, target - self.state.cursor)
    open_row(self)
  elseif self.cache.page_lines then
    local entry = self.cache.page_lines[event.y + self.cache.scroll]
    if entry and entry.target then go_to(self, entry.target) end
  elseif row.file then self.state.reading = true end
end

local function mouse(self, event)
  if self.cache.failure or not self.cache.list_width then return end
  local over_list = event.x <= self.cache.list_width + 1
  local row, rows = current(self)
  if event.kind == "wheel" then
    local by = event.dy or 0
    if over_list then move_cursor(self, by) self.state.reading = nil
    else scroll_right(self, by * 3) end
  elseif event.kind == "press" and event.button == "left" then press(self, event, row, rows) end
  self:redraw()
end

local function install_analysis(self)
  local file = current(self).file
  if not file then
    load_analysis(self)
    self.cache.rows, self.state.open, self.state.cursor = nil, nil, 1
    return
  end
  keep_place(self, file, function() load_analysis(self) end)
  show_group(self, file.owner or 1)
  put_cursor_on(self, file)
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
      self.cache.reviewed = load_reviewed(self.options.session)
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
          reviewed = count_reviewed(self, self.cache.review.files), files = #self.cache.review.files,
        }
      end,
    },
  },
}
