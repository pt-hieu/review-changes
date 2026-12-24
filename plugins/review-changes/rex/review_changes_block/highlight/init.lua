local LONGEST_LINE = 2000

local function set(words)
  local members = {}
  for word in words:gmatch("%S+") do members[word] = true end
  return members
end

local C_WORDS = set[[
  abstract as async await break case catch chan class const constexpr continue debugger default defer defmodule
  delete do else enum explicit export extends extern false final finally fn for foreach from func function go goto
  if impl implements import in inline instanceof interface internal is let loop match mod move mut namespace new nil
  null nullptr of operator override package private protected pub public range readonly return sealed select self
  static struct super switch template this throw throws trait true try type typedef typename typeof undefined union
  unsafe use using val var virtual void volatile when where while with yield bool boolean byte char double float int
  long number object short string unsigned
]]
local HASH_WORDS = set[[
  and as assert async await begin break case class continue def del do done elif else elsif end ensure esac except
  exec export False false fi finally for from function global if import in is lambda local module next nil None
  nonlocal not null or pass raise readonly rescue return select self set shift source then True true try unless
  until when while with yield
]]
local DASH_WORDS = set[[
  add all alter and as asc begin between break by case column commit constraint create cross default delete desc
  distinct do drop else elseif end exists false for foreign from full function goto group having if in index inner
  insert into is join key left like limit local nil not null offset on or order outer primary references repeat
  replace return returning right rollback select set table then true union unique until update using values view when
  where while with
]]

local C_FAMILY = { line = "//", block = true, quotes = "\"'`", words = C_WORDS }
local HASH_FAMILY = { line = "#", quotes = "\"'", words = HASH_WORDS }
local LUA = { line = "--", quotes = "\"'", words = DASH_WORDS }
local SQL = { line = "--", quotes = "'", words = DASH_WORDS, any_case = true }
local STYLES = { block = true, quotes = "\"'", words = {} }

local FAMILIES = {
  { C_FAMILY, "ts tsx mts cts js jsx mjs cjs go rs java kt kts swift c h cc cpp cxx hpp m cs php scala dart zig json jsonc json5 proto scss less vue svelte" },
  { HASH_FAMILY, "py rb sh bash zsh fish yaml yml toml tf ex exs pl r conf ini dockerfile makefile justfile gemfile" },
  { LUA, "lua" }, { SQL, "sql" }, { STYLES, "css" },
}
local LANGUAGES = {}
for _, entry in ipairs(FAMILIES) do
  for name in entry[2]:gmatch("%S+") do LANGUAGES[name] = entry[1] end
end

local function language_of(path)
  local name = path:match("[^/]+$") or path
  return LANGUAGES[(name:match("%.([^.]+)$") or name):lower()]
end

local function string_end(text, from, quote)
  local at = from + 1
  while at <= #text do
    local character = text:sub(at, at)
    if character == "\\" then at = at + 1 elseif character == quote then return at end
    at = at + 1
  end
  return #text
end

return function(text, path)
  local language = language_of(path)
  if not language or #text > LONGEST_LINE then return {} end
  local ranges, at = {}, 1
  local function add(to, value)
    ranges[#ranges + 1] = { from = at, to = to, value = value }
    at = to + 1
  end
  if language.block and text:find("^%s*%*[%s/]") or language.block and text:find("^%s*%*$") then
    add(#text, "comment")
    return ranges
  end
  while at <= #text do
    local character = text:sub(at, at)
    if language.line and text:sub(at, at + #language.line - 1) == language.line
      and (language.line ~= "#" or at == 1 or text:sub(at - 1, at - 1):find("%s")) then
      add(#text, "comment")
    elseif language.block and text:sub(at, at + 1) == "/*" then
      local _, stop = text:find("*/", at + 2, true)
      add(stop or #text, "comment")
    elseif language.quotes:find(character, 1, true) then
      add(string_end(text, at, character), "string")
    elseif character:find("[%a_\128-\255]") then
      local _, stop = text:find("^[%w_\128-\255]+", at)
      local word = text:sub(at, stop)
      if language.words[language.any_case and word:lower() or word] then add(stop, "keyword") else at = stop + 1 end
    elseif character:find("%d") then
      local _, stop = text:find("^[%w_.]+", at)
      add(stop, "number")
    else at = at + 1 end
  end
  return ranges
end
