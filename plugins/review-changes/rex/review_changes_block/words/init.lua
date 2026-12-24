local LONGEST_LINE = 1000
local MOST_COMPARISONS = 4000
local MOST_CHANGED = 0.7

local function is_inside_character(text, at)
  local byte = text:byte(at)
  return byte ~= nil and byte >= 128 and byte < 192
end

local function split(text, from, to)
  local words, at = {}, from
  while at <= to do
    local _, stop = text:find("^[%w_\128-\255]+", at)
    if not stop then _, stop = text:find("^%s+", at) end
    stop = math.min(stop or at, to)
    words[#words + 1] = { from = at, to = stop, text = text:sub(at, stop), value = true }
    at = stop + 1
  end
  return words
end

local function keep_common(old, new)
  if #old * #new > MOST_COMPARISONS then return end
  local lengths = {}
  for row = #old + 1, 1, -1 do
    lengths[row] = {}
    for column = #new + 1, 1, -1 do
      if row > #old or column > #new then lengths[row][column] = 0
      elseif old[row].text == new[column].text then lengths[row][column] = lengths[row + 1][column + 1] + 1
      else lengths[row][column] = math.max(lengths[row + 1][column], lengths[row][column + 1]) end
    end
  end
  local row, column = 1, 1
  while row <= #old and column <= #new do
    if old[row].text == new[column].text then
      old[row].value, new[column].value = false, false
      row, column = row + 1, column + 1
    elseif lengths[row + 1][column] >= lengths[row][column + 1] then row = row + 1
    else column = column + 1 end
  end
end

local function changed_ranges(words, length)
  local ranges, changed = {}, 0
  for _, word in ipairs(words) do
    local last = ranges[#ranges]
    if word.value then
      changed = changed + word.to - word.from + 1
      if last and last.to + 1 == word.from then last.to = word.to
      else ranges[#ranges + 1] = { from = word.from, to = word.to, value = true } end
    end
  end
  return ranges, changed > length * MOST_CHANGED
end

return function(old, new)
  if #old > LONGEST_LINE or #new > LONGEST_LINE then return {}, {} end
  local shared = math.min(#old, #new)
  local prefix = 0
  while prefix < shared and old:byte(prefix + 1) == new:byte(prefix + 1) do prefix = prefix + 1 end
  while prefix > 0 and (is_inside_character(old, prefix + 1) or is_inside_character(new, prefix + 1)) do prefix = prefix - 1 end
  local suffix = 0
  while suffix < shared - prefix and old:byte(#old - suffix) == new:byte(#new - suffix) do suffix = suffix + 1 end
  while suffix > 0 and is_inside_character(old, #old - suffix + 1) do suffix = suffix - 1 end
  local old_words, new_words = split(old, prefix + 1, #old - suffix), split(new, prefix + 1, #new - suffix)
  keep_common(old_words, new_words)
  local old_ranges, is_old_rewritten = changed_ranges(old_words, #old)
  local new_ranges, is_new_rewritten = changed_ranges(new_words, #new)
  if is_old_rewritten or is_new_rewritten then return {}, {} end
  return old_ranges, new_ranges
end
