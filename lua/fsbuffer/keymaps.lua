local keymaps = {}
local actions = require("fsbuffer.action")

local return_normal = function()
  local esc = vim.api.nvim_replace_termcodes("<esc>", true, false, true)
  vim.api.nvim_feedkeys(esc, "n", false)
  keymaps.mode = "n"
end

local add_action = function(self)
  local row = vim.api.nvim_buf_line_count(self.buf)
  vim.api.nvim_buf_set_lines(self.buf, row, row, true, { "" })
  self:set_indent_extmark(row)
  vim.api.nvim_win_set_cursor(0, { row + 1, 0 })
end

local replace = function(new_char)
  local start_row, end_row, start_col, end_col = actions:range()

  for lnum = start_row, end_row, 1 do
    vim.api.nvim_buf_set_text(
      0,
      lnum - 1,
      start_col - 1,
      lnum - 1,
      end_col,
      { new_char }
    )
  end
  return_normal()
  return start_row, end_row
end

local function IsComplexKey(str)
  local s = str:lower()
  if
    s:find("<c%-", 1, false)
    or s:find("<m%-", 1, false)
    or s:find("<a%-", 1, false)
  then
    return true
  else
    return false
  end
end

local function mark_cut_range(self, start_row, end_row)
  if not self.cwd or not self.lines then
    return
  end
  start_row = math.max(start_row, 2)
  end_row = math.min(end_row, #self.lines + 1)
  if start_row > end_row then
    return
  end
  self.action = "cut"
  for i = start_row, end_row, 1 do
    local line = self.lines[i - 1]
    if line then
      table.insert(self.cut_list, {
        path = self.cwd,
        name = line.name,
        ["type"] = line.type,
        idx = i - 1,
      })
      line.dired = true
    end
  end
  self.last_cursor_row = start_row
end

local function operator_range()
  local start_mark = vim.api.nvim_buf_get_mark(0, "[")
  local end_mark = vim.api.nvim_buf_get_mark(0, "]")
  return start_mark[1], end_mark[1]
end

_G.fsbuffer_cut_operator = function()
  local start_row, end_row = operator_range()
  mark_cut_range(keymaps, start_row, end_row)
  if keymaps.buf then
    vim.schedule(function()
      if keymaps.buf then
        keymaps:update_buffer_render()
      end
    end)
  end
end

_G.fsbuffer_yank_operator = function()
  local start_row, end_row = operator_range()
  if not keymaps.cwd or not keymaps.lines then
    return
  end
  start_row = math.max(start_row, 2)
  end_row = math.min(end_row, #keymaps.lines + 1)
  if start_row > end_row then
    return
  end
  keymaps.action = "yank"
  for i = start_row, end_row, 1 do
    local line = keymaps.lines[i - 1]
    if line then
      table.insert(keymaps.yank_list, {
        path = keymaps.cwd,
        name = line.name,
        ["type"] = line.type,
      })
    end
  end
end

function keymaps:setup()
  local sort_mode = { "n" }
  if IsComplexKey(self.cfg.keymap.sort) then
    table.insert(sort_mode, "i")
  end
  local t = {
    -- visual block
    {
      action = function()
        self.mode = "\22"
        return "<C-v>"
      end,
      mode = "n",
      key = "<C-v>",
      opts = { noremap = true, buffer = true, expr = true },
    },

    -- visual
    {
      action = function()
        self.mode = "v"
        return "v"
      end,
      mode = "n",
      key = "v",
      opts = { noremap = true, buffer = true, expr = true },
    },

    -- visual line
    {
      action = function()
        self.mode = "V"
        return "V"
      end,
      mode = "n",
      key = "V",
      opts = { noremap = true, buffer = true, expr = true },
    },

    -- move down
    {
      action = function()
        local row = vim.api.nvim_win_get_cursor(0)[1]
        if row == (1 + #self.lines) then
          vim.schedule(function()
            pcall(vim.api.nvim_win_set_cursor, 0, { 2, 0 })
          end)
          return ""
        else
          return "j"
        end
      end,
      mode = "n",
      key = { "j", "<C-j>" },
      opts = { noremap = true, buffer = true, expr = true },
    },

    -- move up
    {
      action = function()
        local row = vim.api.nvim_win_get_cursor(0)[1]
        if row == 2 then
          vim.schedule(function()
            pcall(vim.api.nvim_win_set_cursor, 0, { #self.lines + 1, 0 })
          end)
          return ""
        end
        return "k"
      end,
      mode = "n",
      key = { "k", "<C-k>" },
      opts = { noremap = true, buffer = true, expr = true },
    },

    -- enter parent dir
    {
      action = function()
        local cwd = self.cwd == "" and "/" or self.cwd
        local parent = vim.fs.dirname(cwd)
        if not parent or parent == "." or parent == "" then
          parent = "/"
        end
        self:update_buffer_render(parent == "/" and "/" or (parent .. "/"))
        -- 路径变化则清空搜索状态
        self.lines_idx_map = nil
      end,
      mode = "n",
      key = self.cfg.keymap.enter_parent_dir,
      opts = { noremap = true, buffer = true },
    },

    -- replace
    {
      action = function()
        local old_cursor = vim.opt.guicursor:get()
        vim.opt.guicursor:append("a:hor20-blinkon200")
        local char_code = vim.fn.getchar()
        vim.opt.guicursor = old_cursor
        local char = type(char_code) == "number" and vim.fn.nr2char(char_code)
          or char_code

        self.mode = "r"
        if char_code == 27 then
          return_normal()
          return
        end
        local start_row, end_row = replace(char)
        self.last_cursor_row = start_row

        local texts =
          vim.api.nvim_buf_get_lines(0, start_row - 1, end_row, true)

        for i, text in ipairs(texts) do
          actions:rename(
            texts,
            start_row + i - 2,
            self.cwd,
            self.lines[start_row + i - 2].name,
            (text:gsub("%s+$", ""))
          )
        end
      end,
      mode = { "x", "n" },
      key = "r",
      opts = { noremap = true, buffer = true },
    },

    -- open
    {
      action = function()
        local row = vim.api.nvim_win_get_cursor(0)[1]
        local idx = row - 1
        if self.lines[idx] == nil then
          return vim.cmd("startinsert!")
        end
        local entry = self.lines[idx]
        local full_path = self.cwd .. "/" .. entry.name
        if entry.type == "directory" then
          self:update_buffer_render(full_path)
        elseif entry.type == "file" then
          self:close()
          vim.cmd.edit(vim.fn.fnameescape(full_path))
          self.cwd = nil
          self.lines = {}
        elseif entry.type == "link" then
          local stat = vim.uv.fs_stat(full_path)
          if stat and stat.type == "directory" then
            self:update_buffer_render(full_path .. "/")
          elseif stat and stat.type == "file" then
            self:close()
            vim.cmd.edit(vim.fn.fnameescape(full_path))
            self.cwd = nil
            self.lines = {}
          end
        end
        self.lines_idx_map = nil
      end,
      mode = "n",
      key = self.cfg.keymap.open,
      opts = { noremap = true, buffer = true },
    },

    {
      action = function()
        if self.mode == "c" then
          if #self.lines == 0 then
            return
          end
          vim.api.nvim_win_set_cursor(0, { 2, 0 })
          return_normal()
          local cr = vim.api.nvim_replace_termcodes("<cr>", true, false, true)
          vim.api.nvim_feedkeys(cr, "m", true)
        elseif self.action == "add" then
          add_action(self)
        end
      end,
      mode = "i",
      key = "<cr>",
      opts = { noremap = true, buffer = true },
    },

    -- close
    {
      action = function()
        self:close()
      end,
      mode = "n",
      key = self.cfg.keymap.close,
      opts = { noremap = true, buffer = true },
    },

    -- search
    {
      action = function()
        self.mode = "c"
        self.action = "normal"
        self.search_base_lines = nil
        self.lines_idx_map = nil
        if self.cwd then
          self:update_buffer_render(self.cwd == "" and "/" or self.cwd)
        end
        vim.api.nvim_buf_attach(self.buf, false, {
          on_lines = function(_, _, _, firstline, _, _)
            if self.mode == "c" then
              if firstline == 0 then
                self.do_search = true
              else
                self.do_search = false
              end
            else
              self.do_search = false
              return true
            end
          end,
        })
        vim.api.nvim_win_set_cursor(0, { 1, 0 })
        vim.cmd("startinsert!")
      end,
      mode = "n",
      key = "/",
      opts = { noremap = true, buffer = true },
    },

    -- add
    {
      action = function()
        if self.lines_idx_map ~= nil then
          self.lines_idx_map = nil
          self:update_buffer_render()
        end
        self.action = "add"
        add_action(self)
        vim.cmd.startinsert()
      end,
      mode = "n",
      key = { "o", "O" },
      opts = { noremap = true, buffer = true },
    },

    -- delete
    {
      action = function()
        if vim.api.nvim_get_mode().mode == "n" then
          vim.api.nvim_feedkeys("vd", "m", true)
        elseif
          vim.api.nvim_get_mode().mode == "\22"
          or vim.api.nvim_get_mode().mode == "v"
          or vim.api.nvim_get_mode().mode == "V"
        then
          vim.api.nvim_feedkeys("d", "m", true)
        end
      end,
      mode = { "x", "n" },
      key = "x",
      opts = { noremap = true, buffer = true },
    },

    -- cut (visual)
    {
      action = function()
        local mode = vim.api.nvim_get_mode().mode
        if mode == "V" then
          local start_row, end_row = actions:range()
          mark_cut_range(self, start_row, end_row)
          vim.schedule(function()
            return_normal()
            self:update_buffer_render()
          end)
        elseif mode == "\22" or mode == "v" then
          vim.schedule(function()
            vim.cmd.FsEdit()
            for idx = self.edit.range.start_row, self.edit.range.end_row, 1 do
              vim.api.nvim_buf_set_text(
                self.buf,
                idx - 1,
                self.edit.range.start_col - 1,
                idx - 1,
                self.edit.range.end_col,
                {}
              )
            end
            self.edit.modified = true
            vim.cmd.FsRename()
            return_normal()
          end)
        end
      end,
      mode = "x",
      key = "d",
      opts = { noremap = true, buffer = true },
    },

    -- cut (normal operator)
    {
      action = function()
        vim.go.operatorfunc = "v:lua.fsbuffer_cut_operator"
        return "g@"
      end,
      mode = "n",
      key = "d",
      opts = { noremap = true, buffer = true, expr = true },
    },

    -- operator-pending d = current line
    {
      action = function()
        return "_"
      end,
      mode = "o",
      key = "d",
      opts = { noremap = true, buffer = true, expr = true },
    },

    -- yank (visual)
    {
      action = function()
        self.action = "yank"
        local start_row, end_row = actions:range()
        for i = start_row, end_row, 1 do
          if self.lines[i - 1] then
            table.insert(self.yank_list, {
              path = self.cwd,
              name = self.lines[i - 1].name,
              ["type"] = self.lines[i - 1].type,
            })
          end
        end
        return "y"
      end,
      mode = "x",
      key = "y",
      opts = { noremap = true, buffer = true, expr = true },
    },

    -- yank (normal operator)
    {
      action = function()
        vim.go.operatorfunc = "v:lua.fsbuffer_yank_operator"
        return "g@"
      end,
      mode = "n",
      key = "y",
      opts = { noremap = true, buffer = true, expr = true },
    },

    -- operator-pending y = current line
    {
      action = function()
        return "_"
      end,
      mode = "o",
      key = "y",
      opts = { noremap = true, buffer = true, expr = true },
    },

    -- paste
    {
      action = function()
        self.action = "paste"
        vim.schedule(function()
          actions:rename_all(self.cut_list)
          actions:paste_all(self.yank_list)
        end)
        return "p"
      end,
      mode = { "x", "n" },
      key = { "p", "P" },
      opts = { noremap = true, buffer = true, expr = true },
    },

    -- substitute
    {
      action = function()
        self.mode = "substitute"

        self.last_cursor_row = vim.api.nvim_win_get_cursor(0)[1]
        vim.api.nvim_buf_attach(0, false, {
          on_lines = function(_, _, _, firstline, lastline, new_lastline)
            for i = math.max(firstline, 1), new_lastline - 1 do
              local line = self.lines[i]
              if line then
                local new_text = (
                  vim.api
                    .nvim_buf_get_lines(0, i, i + 1, true)[1]
                    :gsub("%s+$", "")
                )
                if new_text ~= line.name then
                  table.insert(self.cut_list, {
                    path = self.cwd,
                    name = line.name,
                    ["type"] = line.type,
                  })
                  actions:rename(
                    self.cut_list,
                    i,
                    self.cwd,
                    line.name,
                    new_text
                  )
                end
              end
            end
            vim.cmd("nohl")
            return true
          end,
        })
        vim.api.nvim_feedkeys(":", "n", false)
      end,
      mode = { "x", "n" },
      key = ":",
      opts = { noremap = true, buffer = true },
    },

    -- sort by time
    {
      action = function()
        table.sort(self.lines, function(a, b)
          if a.mtime and b.mtime then
            return a.mtime > b.mtime
          end
          vim.notify_once(
            "Search mode does not support sorting by time.",
            vim.log.levels.WARN,
            { title = "Fsbuffer" }
          )
          return false
        end)
        self:update_buffer_render()
      end,
      mode = sort_mode,
      key = self.cfg.keymap.sort,
      opts = { noremap = true, buffer = true },
    },

    -- others
    {
      action = function()
        return "<esc>"
      end,
      mode = "i",
      key = "<C-j>",
      opts = { noremap = true, buffer = true, expr = true },
    },
  }

  for _, map in ipairs(t) do
    if type(map.key) == "string" then
      vim.keymap.set(map.mode, map.key, map.action, map.opts)
    elseif type(map.key) == "table" then
      for _, key in ipairs(map.key) do
        vim.keymap.set(map.mode, key, map.action, map.opts)
      end
    end
  end
end

return keymaps
