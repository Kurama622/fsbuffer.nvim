local actions = {}

local format = require("fsbuffer.format")
local log = require("fsbuffer.log")

local function path_exists(path)
  return vim.uv.fs_lstat(path) ~= nil
end

local function remove_path(path, item_type)
  if item_type == "directory" then
    local handle = vim.uv.fs_scandir(path)
    if not handle then
      return false, "cannot read directory: " .. path
    end
    while true do
      local name = vim.uv.fs_scandir_next(handle)
      if not name then
        break
      end
      local p = path .. "/" .. name
      local stat = vim.uv.fs_lstat(p)
      local ok, err
      if stat and stat.type == "directory" then
        ok, err = remove_path(p, "directory")
      else
        ok, err = vim.uv.fs_unlink(p)
      end
      if not ok then
        return false, err or ("failed to delete: " .. p)
      end
    end
    local ok, err = vim.uv.fs_rmdir(path)
    if not ok then
      return false, err or ("failed to remove directory: " .. path)
    end
    return true
  end
  local ok, err = vim.uv.fs_unlink(path)
  if not ok then
    return false, err or ("failed to delete: " .. path)
  end
  return true
end

local function copy_link(src, dest)
  local target, err = vim.uv.fs_readlink(src)
  if not target then
    log.warn("Failed to read symlink " .. src .. ": " .. tostring(err))
    return false
  end
  local ok, err2 = vim.uv.fs_symlink(target, dest)
  if not ok then
    log.warn("Failed to copy symlink " .. src .. ": " .. tostring(err2))
    return false
  end
  return true
end

local function finish_rename(t, self, render_cursor)
  table.remove(t, 1)
  if vim.tbl_isempty(t) and self.buf then
    self:update_buffer_render()
    if render_cursor and self.win and vim.api.nvim_win_is_valid(self.win) then
      vim.api.nvim_win_set_cursor(
        self.win,
        { vim.api.nvim_buf_line_count(self.buf), 0 }
      )
    end
  end
end

function actions:range()
  local start_pos = vim.fn.getpos("v")
  local end_pos = vim.fn.getpos(".")
  local start_row, start_col = start_pos[2], start_pos[3]
  local end_row, end_col = end_pos[2], end_pos[3]

  if
    start_row > end_row or (start_row == end_row and start_col > end_col)
  then
    start_row, end_row = end_row, start_row
    start_col, end_col = end_col, start_col
  end
  return start_row, end_row, start_col, end_col
end

function actions:visual_range()
  local start_pos = vim.fn.getpos("'<")
  local end_pos = vim.fn.getpos("'>")
  local start_row, start_col = start_pos[2], start_pos[3]
  local end_row, end_col = end_pos[2], end_pos[3]

  if
    start_row > end_row or (start_row == end_row and start_col > end_col)
  then
    start_row, end_row = end_row, start_row
    start_col, end_col = end_col, start_col
  end
  return start_row, end_row, start_col, end_col
end

function actions:update_path_detail(idx, cwd, name)
  local stat = vim.uv.fs_lstat(cwd .. "/" .. name)
  if stat then
    self.max_name_width = math.max(self.max_name_width, #name)
    local username = format.username(stat.uid) or "nil"
    self.max_user_width = math.max(self.max_user_width, #username)
    local date = format.friendly_time(stat.mtime.sec) or "nil"
    self.max_date_width = math.max(self.max_date_width, #date)
    if self.lines[idx] then
      self.lines[idx].username = username
      self.lines[idx].date = date
      self.lines[idx].mode = format.permissions(stat.mode)
      self.lines[idx].size = format.size(stat.size)
      self.lines[idx].type = stat.type
      self.lines[idx].mtime = stat.mtime.sec
    end
    self.last_cursor_row = idx + 1
  end
end

function actions:append_path_detail(cwd, name)
  local stat = vim.uv.fs_lstat(cwd .. "/" .. name)
  if stat then
    local t = stat.type
    local display_name = t == "directory" and (name .. "/") or name
    for _, line in ipairs(self.lines) do
      if line.name == display_name then
        return
      end
    end
    self.max_name_width = math.max(self.max_name_width, #name)
    local username = format.username(stat.uid) or "nil"
    self.max_user_width = math.max(self.max_user_width, #username)
    local date = format.friendly_time(stat.mtime.sec) or "nil"
    self.max_date_width = math.max(self.max_date_width, #date)

    table.insert(self.lines, {
      ["name"] = display_name,
      ["type"] = t,
      ["mode"] = format.permissions(stat.mode),
      ["size"] = format.size(stat.size),
      ["username"] = username,
      ["date"] = date,
      ["dired"] = false,
      ["mtime"] = stat.mtime.sec,
    })
  end
end

function actions:create_dir(base_dir, path)
  local full = base_dir .. "/" .. path
  local ok, err = vim.uv.fs_mkdir(full, 493)
  if not ok and err and not tostring(err):find("EEXIST", 1, true) then
    log.warn("Failed to create directory " .. full .. ": " .. tostring(err))
  end
  return ok ~= nil
end

function actions:create_file(base_dir, path)
  local full = base_dir .. "/" .. path
  local fd, err = vim.uv.fs_open(full, "wx", 438)
  if not fd then
    if err and tostring(err):find("EEXIST", 1, true) then
      log.warn("File already exists: " .. full)
    else
      log.warn("Failed to create file " .. full .. ": " .. tostring(err))
    end
    return false
  end
  vim.uv.fs_close(fd)
  return true
end

function actions:create_dir_recursive(path)
  local parts = vim.split(path, "/", { plain = true, trimempty = true })
  local base_dir = self.cwd

  for i, part in ipairs(parts) do
    self:create_dir(base_dir, part)
    if i == 1 then
      self:append_path_detail(self.cwd, part)
    end
    base_dir = base_dir .. "/" .. part
  end
end

function actions:create_file_recursive(path)
  local parts = vim.split(path, "/", { plain = true, trimempty = true })
  local base_dir = self.cwd

  for i, part in ipairs(parts) do
    if i == #parts then
      self:create_file(base_dir, part)
    else
      self:create_dir(base_dir, part)
      base_dir = base_dir .. "/" .. part
    end
    if i == 1 then
      self:append_path_detail(self.cwd, part)
    end
  end
end

function actions:create_and_render()
  local lines =
    vim.api.nvim_buf_get_lines(self.buf, self.last_cursor_row - 1, -1, true)
  for _, name in ipairs(lines) do
    if name:match("/$") then
      actions:create_dir_recursive(name)
    else
      actions:create_file_recursive(name)
    end
  end
  self.action = "normal"

  self:update_buffer_render()
end

function actions:rename(t, idx, raw_dir, text, new_text)
  local is_directory = new_text:sub(-1) == "/"
  local clean_new = is_directory and new_text:sub(1, -2) or new_text
  local src = (raw_dir .. "/" .. text):gsub("/+$", "")
  local dest = (self.cwd .. "/" .. clean_new):gsub("/+$", "")

  if src ~= dest and path_exists(dest) then
    vim.schedule(function()
      log.error("Target already exists: " .. dest)
      finish_rename(t, self, false)
    end)
    return
  end

  vim.uv.fs_rename(src, dest, function(err)
    vim.schedule(function()
      local render_cursor = false
      if err then
        log.error(tostring(err))
      elseif raw_dir == self.cwd then
        if self.lines[idx] then
          local stat = vim.uv.fs_lstat(dest)
          local new_type = stat and stat.type or self.lines[idx].type
          self.lines[idx].type = new_type
          self.lines[idx].name = new_type == "directory" and (clean_new .. "/")
            or clean_new
          self.lines[idx].dired = false
          self:update_path_detail(idx, self.cwd, clean_new)
        end
      else
        self:append_path_detail(self.cwd, clean_new)
        render_cursor = true
      end
      finish_rename(t, self, render_cursor)
    end)
  end)
end

function actions:rename_all(t)
  for _, item in ipairs(t) do
    self:rename(t, item.idx, item.path, item.name, item.name)
  end
end

function actions:remove_all(t)
  if vim.tbl_isempty(t) then
    return
  end
  local items = {}
  for _, item in ipairs(t) do
    items[#items + 1] = item
  end

  local removed_indices = {}
  local failed = {}
  for _, item in ipairs(items) do
    local path = (item.path .. "/" .. item.name):gsub("/+$", "")
    local item_type = item.type == "directory" and "directory" or "file"
    local ok, err = remove_path(path, item_type)
    if ok then
      if item.path == self.cwd then
        local idx = item.idx
        if not (idx and self.lines[idx] and self.lines[idx].name == item.name) then
          idx = nil
          for j, line in ipairs(self.lines) do
            if line.name == item.name then
              idx = j
              break
            end
          end
        end
        if idx then
          removed_indices[#removed_indices + 1] = idx
        end
      end
    else
      log.error("Failed to delete " .. path .. ": " .. tostring(err))
      failed[#failed + 1] = item
    end
  end

  for i = #t, 1, -1 do
    t[i] = nil
  end
  for _, item in ipairs(failed) do
    t[#t + 1] = item
  end

  if #removed_indices > 0 then
    table.sort(removed_indices, function(a, b)
      return a > b
    end)
    local last
    for _, idx in ipairs(removed_indices) do
      if idx ~= last and self.lines[idx] then
        table.remove(self.lines, idx)
      end
      last = idx
    end
  end

  if self.buf then
    self:update_buffer_render()
  end
end

function actions:paste_all(t)
  if vim.tbl_isempty(t) then
    return
  end
  for _, item in ipairs(t) do
    local is_dir = item.type == "directory"
    local basename = is_dir and item.name:sub(1, -2) or item.name
    local src = (item.path .. "/" .. basename):gsub("/+$", "")
    if src == (self.cwd .. "/" .. basename) then
      basename = "_" .. basename
    end
    if path_exists(self.cwd .. "/" .. basename) then
      local i = 1
      local stem = basename
      while path_exists(self.cwd .. "/" .. stem .. "_" .. i) do
        i = i + 1
      end
      basename = stem .. "_" .. i
    end
    local desc = self.cwd .. "/" .. basename
    if is_dir then
      local function copy_dir(source, dest)
        local stat = vim.uv.fs_lstat(source)
        if not stat then
          log.warn("The dir does not exist: " .. source)
          return
        end
        local ok, err = vim.uv.fs_mkdir(dest, stat.mode % 512)
        if not ok then
          log.warn("Failed to create directory " .. dest .. ": " .. tostring(err))
          return
        end

        local handle = vim.uv.fs_scandir(source)
        if not handle then
          return
        end

        while true do
          local name = vim.uv.fs_scandir_next(handle)
          if not name then
            break
          end

          local src_path = source .. "/" .. name
          local dest_path = dest .. "/" .. name
          local entry_stat = vim.uv.fs_lstat(src_path)
          if entry_stat then
            if entry_stat.type == "directory" then
              copy_dir(src_path, dest_path)
            elseif entry_stat.type == "link" then
              copy_link(src_path, dest_path)
            else
              local copied, copy_err = vim.uv.fs_copyfile(src_path, dest_path)
              if not copied then
                log.warn(
                  "Failed to copy " .. src_path .. ": " .. tostring(copy_err)
                )
              end
            end
          end
        end
      end
      copy_dir(src, desc)
    elseif item.type == "link" then
      copy_link(src, desc)
    elseif item.type == "file" then
      local ok, err = vim.uv.fs_copyfile(src, desc)
      if not ok then
        log.warn("Failed to copy " .. src .. ": " .. tostring(err))
      end
    end
    self:append_path_detail(self.cwd, basename)
  end

  self.yank_list = {}
  self:update_buffer_render()
  if self.win and vim.api.nvim_win_is_valid(self.win) then
    vim.api.nvim_win_set_cursor(
      self.win,
      { vim.api.nvim_buf_line_count(self.buf), 0 }
    )
  end
end

return actions
