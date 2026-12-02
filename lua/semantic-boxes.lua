-- Convert presentation-style semantic boxes into native Quarto callouts.
-- Native callouts survive both HTML and Typst/PDF rendering, while ordinary
-- fenced-div classes are discarded by Pandoc's Typst writer. In Typst output
-- the filter also keeps typographic quotes as typed (see `typst_quotes()`).

local semantic_types = {
  ["box-question"] = "question",
  ["panel-question"] = "question",
  ["card-question"] = "question",
  ["box-result"] = "important",
  ["panel-result"] = "important",
  ["card-result"] = "important",
  ["card-insight"] = "important",
  ["box-data"] = "tip",
  ["panel-data"] = "tip",
  ["card-data"] = "tip",
  ["box-extra"] = "note",
  ["box-rule"] = "note",
  ["card-rule"] = "note",
  ["panel-note"] = "note",
  ["box-warning"] = "caution",
  ["panel-warning"] = "caution",
  ["card-warning"] = "caution"
}

local title_classes = {
  ["panel-title"] = true,
  ["panel-lead"] = true,
  ["card-title"] = true
}

local function semantic_type(div)
  for _, class_name in ipairs(div.classes) do
    local callout_type = semantic_types[class_name]
    if callout_type ~= nil then
      return callout_type
    end
  end
  return nil
end

local function filtered_classes(classes)
  local result = pandoc.List()
  for _, class_name in ipairs(classes) do
    if semantic_types[class_name] == nil then
      result:insert(class_name)
    elseif class_name == "box-extra" then
      result:insert("callout-extra")
    end
  end
  return result
end

local function title_from_first_block(content)
  local first_block = content[1]
  if first_block == nil or first_block.t ~= "Para" then
    return nil
  end

  local first_inline = first_block.content[1]
  if first_inline == nil or first_inline.t ~= "Span" then
    return nil
  end

  for _, class_name in ipairs(first_inline.classes) do
    if title_classes[class_name] then
      content:remove(1)
      return first_inline.content
    end
  end

  return nil
end

local function parse_boolean(value)
  if value == "true" then
    return true
  elseif value == "false" then
    return false
  end
  return nil
end

local function is_typst_output()
  return quarto ~= nil and quarto.doc ~= nil and quarto.doc.is_format("typst")
end

-- Typographic quotes in Typst output.
-- Pandoc's Typst writer turns the Unicode quotes “ ” ‘ ’ into straight
-- quotes, and Typst then sets those as smart quotes by its own rules. With
-- `lang: cs` an unpaired straight quote becomes an opening quote, so the
-- closing “ of „…“ prints as a second „. Pass these quotes to Typst as raw
-- text, exactly as typed. Pandoc reads a straight closing quote after „
-- (as in „slovo") as ”; while a „ is open, print it as the Czech “.
local quote_pattern = "\226\128[\152\153\156\157\158]" -- ‘ ’ “ ” „
local czech_open_double = "\226\128\158" -- „ (U+201E)
local left_double = "\226\128\156" -- “ (U+201C)
local right_double = "\226\128\157" -- ” (U+201D)

local function typst_quotes(inlines)
  local result = pandoc.Inlines({})
  local czech_quote_open = false
  local changed = false

  for _, inline in ipairs(inlines) do
    if inline.t ~= "Str" or not inline.text:find(quote_pattern) then
      result:insert(inline)
    else
      local text = inline.text
      local position = 1
      local plain = ""
      while true do
        local first, last = text:find(quote_pattern, position)
        if first == nil then
          break
        end
        local quote = text:sub(first, last)
        plain = plain .. text:sub(position, first - 1)
        if quote == czech_open_double then
          plain = plain .. quote
          czech_quote_open = true
        else
          if plain ~= "" then
            result:insert(pandoc.Str(plain))
            plain = ""
          end
          if quote == right_double and czech_quote_open then
            quote = left_double
          end
          if quote == left_double or quote == right_double then
            czech_quote_open = false
          end
          result:insert(pandoc.RawInline("typst", quote))
          changed = true
        end
        position = last + 1
      end
      plain = plain .. text:sub(position)
      if plain ~= "" then
        result:insert(pandoc.Str(plain))
      end
    end
  end

  if changed then
    return result
  end
  return nil
end

function Inlines(inlines)
  if not is_typst_output() then
    return nil
  end
  return typst_quotes(inlines)
end

-- Typst has no tabs: Quarto's fallback prints every tab one after another and
-- turns each tab title into a numbered heading in the table of contents.
-- Quarto parses `.panel-tabset` into a custom Tabset node before user filters
-- run, so handle that node and replace the tab titles with bold labels.
function Tabset(tabset)
  if not is_typst_output() then
    return nil
  end

  local blocks = pandoc.Blocks({})
  for i = 1, #tabset.tabs do
    local tab = tabset.tabs[i]
    blocks:insert(pandoc.Para({ pandoc.Strong(quarto.utils.as_inlines(tab.title)) }))
    blocks:extend(quarto.utils.as_blocks(tab.content))
  end
  return blocks
end

function Div(div)
  local callout_type = semantic_type(div)
  if callout_type == nil then
    return nil
  end

  -- In Typst the callout colour follows the callout type only, so "note"
  -- would give optional `box-extra` material the same colour as `box-rule`.
  -- Use the grey "tip" colour instead, so every optional (Doplňující) box
  -- looks the same as `box-data`. HTML keeps its own `callout-extra` style.
  if is_typst_output() and div.classes:includes("box-extra") then
    callout_type = "tip"
  end

  local title = div.attributes["title"]
  -- A title given as an attribute is a plain string that the quote handling
  -- above never sees; parse it, so its quotes print as typed too.
  if is_typst_output() and title ~= nil and title:find(quote_pattern) then
    local title_blocks = pandoc.read(title, "markdown").blocks
    if #title_blocks == 1 and title_blocks[1].content ~= nil then
      title = typst_quotes(title_blocks[1].content) or title_blocks[1].content
    end
  end
  if title == nil or title == "" then
    title = title_from_first_block(div.content)
  end

  local attributes = {}
  for name, value in pairs(div.attributes) do
    if name ~= "title" and name ~= "collapse" and name ~= "appearance" then
      attributes[name] = value
    end
  end

  return quarto.Callout({
    type = callout_type,
    title = title,
    content = div.content,
    collapse = parse_boolean(div.attributes["collapse"]),
    appearance = div.attributes["appearance"],
    icon = false,
    attr = pandoc.Attr(
      div.identifier,
      filtered_classes(div.classes),
      attributes
    )
  })
end
