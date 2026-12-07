-- Precompute the icon tables shipped by this plugin.
--
-- Base layer : nvim-tree/nvim-web-devicons (the original project this fork
--              derives from). Supplies every icon we do not override.
-- Overlay    : lua/nvim-material-icon/material.lua (the Material set plus the
--              extra filetypes kept from the Neovim config). Always wins.
--
-- The result is written directly to lua/nvim-web-devicons/{default,light}/
-- and lua/nvim-web-devicons/filetypes.lua, so the plugin has nothing to merge
-- at runtime.
--
-- Usage (from the repo root):
--   lua scripts/merge_icons.lua
--   lua scripts/merge_icons.lua --base ~/.local/share/nvim/lazy/nvim-web-devicons
--   lua scripts/merge_icons.lua --check
--
-- Options:
--   --base PATH|URL   Local checkout or git URL of nvim-web-devicons.
--                     Default: clone nvim-tree/nvim-web-devicons (master).
--   --overlay FILE    Overlay table. Default: lua/nvim-material-icon/material.lua
--   --repo DIR        Repository root. Default: current working directory.
--   --ref REF         Git ref used when cloning. Default: master
--   --check           Do not write; exit 1 if any generated file is stale.
--   --keep-temp       Do not remove the temporary clone.

local SCRIPT = "scripts/merge_icons.lua"

-------------------------------------------------------------------------------
-- CLI
-------------------------------------------------------------------------------

local function fail(msg)
    io.stderr:write(SCRIPT .. ": " .. msg .. "\n")
    os.exit(1)
end

local function parse_args(argv)
    local opts = {
        repo = ".",
        overlay = "lua/nvim-material-icon/material.lua",
        base = nil,
        ref = "master",
        check = false,
        keep_temp = false,
    }

    local i = 1

    local function value(flag)
        i = i + 1
        if argv[i] == nil then
            fail(flag .. " needs a value")
        end
        return argv[i]
    end

    while i <= #argv do
        local a = argv[i]
        if a == "--base" then
            opts.base = value(a)
        elseif a == "--overlay" then
            opts.overlay = value(a)
        elseif a == "--repo" then
            opts.repo = value(a)
        elseif a == "--ref" then
            opts.ref = value(a)
        elseif a == "--check" then
            opts.check = true
        elseif a == "--keep-temp" then
            opts.keep_temp = true
        elseif a == "--help" or a == "-h" then
            print(([[
%s — merge nvim-web-devicons with the Material overlay.

  --base PATH|URL   nvim-web-devicons checkout (default: clone %s)
  --overlay FILE    overlay table (default: lua/nvim-material-icon/material.lua)
  --repo DIR        repository root (default: .)
  --ref REF         branch/tag to clone (default: master)
  --check           verify without writing (exit 1 when stale)
  --keep-temp       keep the temporary clone
]]):format(SCRIPT, "nvim-tree/nvim-web-devicons"))
            os.exit(0)
        else
            fail("unknown option: " .. a)
        end
        i = i + 1
    end

    if not opts.base or opts.base == "" then
        opts.base = os.getenv("NVIM_WEB_DEVICONS_DIR")
    end

    return opts
end

-------------------------------------------------------------------------------
-- Small helpers
-------------------------------------------------------------------------------

local function shquote(s)
    return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

local function exists(path)
    local f = io.open(path, "r")
    if f then
        f:close()
        return true
    end
    return false
end

local function read_file(path)
    local f, err = io.open(path, "r")
    if not f then
        return nil, err
    end
    local data = f:read("*a")
    f:close()
    return data
end

local function write_file(path, data)
    local f, err = io.open(path, "w")
    if not f then
        return nil, err
    end
    f:write(data)
    f:close()
    return true
end

local function sorted_keys(tbl)
    local keys = {}
    for k in pairs(tbl) do
        keys[#keys + 1] = k
    end
    table.sort(keys)
    return keys
end

local function count(tbl)
    local n = 0
    for _ in pairs(tbl) do
        n = n + 1
    end
    return n
end

local function quote(s)
    s = tostring(s)
    s = s:gsub("\\", "\\\\"):gsub('"', '\\"')
    s = s:gsub("\n", "\\n"):gsub("\r", "\\r"):gsub("\t", "\\t")
    return '"' .. s .. '"'
end

local function is_empty(tbl)
    return tbl == nil or next(tbl) == nil
end

-------------------------------------------------------------------------------
-- cterm approximation (only used when a color has no cterm_color)
-------------------------------------------------------------------------------

local function build_palette()
    local p = {}
    local base = {
        "#000000", "#800000", "#008000", "#808000", "#000080", "#800080", "#008080", "#c0c0c0",
        "#808080", "#ff0000", "#00ff00", "#ffff00", "#0000ff", "#ff00ff", "#00ffff", "#ffffff",
    }
    for i = 1, 16 do
        p[i - 1] = base[i]
    end
    local levels = { 0, 95, 135, 175, 215, 255 }
    local idx = 16
    for r = 1, 6 do
        for g = 1, 6 do
            for b = 1, 6 do
                p[idx] = string.format("#%02x%02x%02x", levels[r], levels[g], levels[b])
                idx = idx + 1
            end
        end
    end
    for i = 0, 23 do
        local v = 8 + i * 10
        p[232 + i] = string.format("#%02x%02x%02x", v, v, v)
    end
    return p
end

local PALETTE = build_palette()

local function rgb(hex)
    local r, g, b = tostring(hex):match("^#?(%x%x)(%x%x)(%x%x)$")
    if not r then
        return nil
    end
    return tonumber(r, 16), tonumber(g, 16), tonumber(b, 16)
end

local function approx_cterm(hex)
    local r, g, b = rgb(hex)
    if not r then
        return nil
    end
    local best, best_dist = 16, math.huge
    for index, phex in pairs(PALETTE) do
        local pr, pg, pb = rgb(phex)
        local dist = 2 * (r - pr) ^ 2 + 4 * (g - pg) ^ 2 + 3 * (b - pb) ^ 2
        if dist < best_dist then
            best_dist, best = dist, index
        end
    end
    return tostring(best)
end

-------------------------------------------------------------------------------
-- Loading
-------------------------------------------------------------------------------

local function normalize_entry(key, entry)
    if type(entry) ~= "table" then
        fail(("entry %q is not a table"):format(tostring(key)))
    end
    if type(entry.icon) ~= "string" or entry.icon == "" then
        fail(("entry %q has no icon"):format(tostring(key)))
    end
    if type(entry.color) ~= "string" or not entry.color:match("^#%x%x%x%x%x%x$") then
        fail(("entry %q has an invalid color: %s"):format(tostring(key), tostring(entry.color)))
    end
    if entry.name == nil then
        fail(("entry %q has no name"):format(tostring(key)))
    end

    return {
        icon = entry.icon,
        color = entry.color,
        cterm_color = entry.cterm_color and tostring(entry.cterm_color) or approx_cterm(entry.color),
        name = tostring(entry.name),
    }
end

local function load_table(path)
    if not exists(path) then
        fail("file not found: " .. path)
    end
    local chunk, err = loadfile(path)
    if not chunk then
        fail(("cannot load %s: %s"):format(path, tostring(err)))
    end
    local ok, data = pcall(chunk)
    if not ok or type(data) ~= "table" then
        fail(("invalid table in %s: %s"):format(path, tostring(data)))
    end
    return data
end

local function normalize_table(tbl, lowercase, origin)
    local out = {}
    local keys = sorted_keys(tbl or {})

    if not lowercase then
        for _, key in ipairs(keys) do
            local k = tostring(key)
            out[k] = normalize_entry(origin .. ":" .. k, tbl[key])
        end
        return out
    end

    -- Mirror nvim-web-devicons' lowercase_keys(): an exact lowercase key wins
    -- over a casing variant of the same key, regardless of iteration order.
    for _, key in ipairs(keys) do
        local k = tostring(key)
        if k:lower() == k then
            out[k] = normalize_entry(origin .. ":" .. k, tbl[key])
        end
    end
    for _, key in ipairs(keys) do
        local k = tostring(key)
        local lk = k:lower()
        if lk ~= k and out[lk] == nil then
            out[lk] = normalize_entry(origin .. ":" .. k, tbl[key])
        end
    end
    return out
end

-- Overlay files may use either the plugin schema or the material schema.
local function overlay_tables(overlay)
    local by_ext = overlay.by_extension
        or overlay.icons_by_file_extension
        or overlay.icons_by_extension
        or {}
    local by_file = overlay.by_filename or overlay.icons_by_filename or {}
    return by_ext, by_file
end

-------------------------------------------------------------------------------
-- Merge + render
-------------------------------------------------------------------------------

-- Overlay wins, base fills the gaps.
local function merge(base, overlay)
    local out = {}
    for k, v in pairs(base or {}) do
        out[k] = v
    end
    for k, v in pairs(overlay or {}) do
        out[k] = v
    end
    return out
end

-- Extension keys are matched against a lowercased filename in get_icon_data(),
-- so keep the original spelling and add a lowercase alias when it is missing.
-- Without this, keys such as `tmLanguage` are unreachable by filename.
local function add_lowercase_aliases(tbl)
    local added = 0
    for _, key in ipairs(sorted_keys(tbl)) do
        local lower = key:lower()
        if lower ~= key and tbl[lower] == nil then
            tbl[lower] = tbl[key]
            added = added + 1
        end
    end
    return added
end

local function render(tbl, header)
    local lines = { "return { -- " .. header }
    for _, key in ipairs(sorted_keys(tbl)) do
        local e = tbl[key]
        lines[#lines + 1] = string.format(
            '\t[%s] = { icon = %s, color = %s, cterm_color = %s, name = %s },',
            quote(key),
            quote(e.icon),
            quote(e.color),
            quote(e.cterm_color),
            quote(e.name)
        )
    end
    lines[#lines + 1] = "}"
    lines[#lines + 1] = ""
    return table.concat(lines, "\n")
end

local function render_filetypes(tbl, header)
    -- Keep the upstream two-line preamble: scripts/sort_filetypes.lua slices
    -- lines 4..-2 when re-sorting.
    local lines = {
        "-- Maps filetypes to icon names",
        "---@type table<string, iconName>",
        "return { -- " .. header,
    }
    for _, key in ipairs(sorted_keys(tbl)) do
        lines[#lines + 1] = string.format("\t[%s] = %s,", quote(key), quote(tbl[key]))
    end
    lines[#lines + 1] = "}"
    lines[#lines + 1] = ""
    return table.concat(lines, "\n")
end

-------------------------------------------------------------------------------
-- Base resolution
-------------------------------------------------------------------------------

local function looks_like_url(s)
    return s:match("^[%w+.-]+://") ~= nil or s:match("^git@") ~= nil
end

local function resolve_base(opts)
    local base = opts.base

    if base and not looks_like_url(base) then
        if not exists(base) then
            fail("base directory not found: " .. base)
        end
        return base, nil
    end

    local url = base or "https://github.com/nvim-tree/nvim-web-devicons.git"
    local tmp = string.format(
        "%s/nvim-material-icon-merge-%d-%d",
        os.getenv("TMPDIR") or "/tmp",
        os.time(),
        math.random(1000, 9999)
    )
    local cmd = string.format(
        "git clone --depth 1 --branch %s %s %s >/dev/null 2>&1",
        shquote(opts.ref),
        shquote(url),
        shquote(tmp)
    )
    local ok = os.execute(cmd)
    if ok ~= true and ok ~= 0 then
        fail("could not clone " .. url .. " (ref " .. opts.ref .. ")")
    end
    return tmp, tmp
end

-- Accept either <root>/lua/nvim-web-devicons or <root>/nvim-web-devicons or a
-- directory that already contains default/ and light/.
local function icons_root(base)
    local candidates = {
        base .. "/lua/nvim-web-devicons",
        base .. "/nvim-web-devicons",
        base,
    }
    for _, dir in ipairs(candidates) do
        if exists(dir .. "/default/icons_by_filename.lua") then
            return dir
        end
    end
    fail("could not find lua/nvim-web-devicons/default in " .. base)
end

-------------------------------------------------------------------------------
-- Main
-------------------------------------------------------------------------------

if math.randomseed then
    math.randomseed(os.time() + math.floor((os.clock() or 0) * 1000))
end

local opts = parse_args(arg or {})
local repo = opts.repo:gsub("/+$", "")

local categories = {
    { field = "icons_by_filename", file = "icons_by_filename.lua", lowercase = true },
    { field = "icons_by_file_extension", file = "icons_by_file_extension.lua", lowercase = false },
    { field = "icons_by_operating_system", file = "icons_by_operating_system.lua", lowercase = false },
    { field = "icons_by_desktop_environment", file = "icons_by_desktop_environment.lua", lowercase = false },
    { field = "icons_by_window_manager", file = "icons_by_window_manager.lua", lowercase = false },
}

local base_path, temp_dir = resolve_base(opts)
local base_icons = icons_root(base_path)

local overlay_path = opts.overlay:sub(1, 1) == "/" and opts.overlay or (repo .. "/" .. opts.overlay)
local overlay = load_table(overlay_path)
local overlay_ext_raw, overlay_file_raw = overlay_tables(overlay)
if is_empty(overlay_ext_raw) and is_empty(overlay_file_raw) then
    fail("overlay has no by_extension/by_filename tables: " .. opts.overlay)
end

local overlay_tables_by_field = {
    icons_by_filename = normalize_table(overlay_file_raw, true, "overlay"),
    icons_by_file_extension = normalize_table(overlay_ext_raw, false, "overlay"),
}

print(("base     : %s"):format(base_icons))
print(("overlay  : %s"):format(opts.overlay))

-- The Neovim config this fork replaces applied `override_by_extension` after
-- `override_by_filename`, so an overlay extension wins even when the base has
-- the same key in the filename table. Flatten the overlay once, with extension
-- priority, and use it to enforce that rule across categories.
local overlay_effective = {}
for key, entry in pairs(overlay_tables_by_field.icons_by_filename or {}) do
    overlay_effective[key] = entry
end
for key, entry in pairs(overlay_tables_by_field.icons_by_file_extension or {}) do
    overlay_effective[key] = entry
end

local function enforce_overlay_priority(tbl)
    local replaced = 0
    for key, entry in pairs(overlay_effective) do
        local current = tbl[key]
        if current ~= nil then
            if current.icon ~= entry.icon or current.color ~= entry.color or current.name ~= entry.name then
                replaced = replaced + 1
            end
            tbl[key] = entry
        end
    end
    return replaced
end

local outputs = {}
local merged = {}

for _, category in ipairs(categories) do
    local dark_rel = "default/" .. category.file
    local light_rel = "light/" .. category.file

    local base_dark = normalize_table(load_table(base_icons .. "/" .. dark_rel), category.lowercase, "base")
    local base_light = normalize_table(load_table(base_icons .. "/" .. light_rel), category.lowercase, "base")

    local overlay_dark = overlay_tables_by_field[category.field] or {}

    -- For the light variant the Material entries keep their current colors (the
    -- fork has always shipped the same palette for both backgrounds); the base
    -- layer keeps its own hand-tuned light palette.
    local dark = merge(base_dark, overlay_dark)
    local light = merge(base_light, overlay_dark)
    -- Only the filename/extension tables feed the merged lookup before OS/DE/WM,
    -- so restricting the cross-category rule to them preserves the dedicated
    -- get_icon_by_operating_system()/desktop_environment()/window_manager() APIs.
    local replaced = 0
    if category.field == "icons_by_filename" or category.field == "icons_by_file_extension" then
        replaced = enforce_overlay_priority(dark)
        enforce_overlay_priority(light)
    end
    local aliases = add_lowercase_aliases(dark)
    add_lowercase_aliases(light)

    merged[category.field] = dark

    outputs[repo .. "/lua/nvim-web-devicons/" .. dark_rel] = render(
        dark,
        ("generated by %s from nvim-web-devicons + %s; do not edit"):format(SCRIPT, opts.overlay)
    )
    outputs[repo .. "/lua/nvim-web-devicons/" .. light_rel] = render(
        light,
        ("generated by %s from nvim-web-devicons + %s; do not edit"):format(SCRIPT, opts.overlay)
    )

    print(("  %-32s %4d base + %4d overlay = %4d%s"):format(
        category.file,
        count(base_dark),
        count(overlay_dark),
        count(dark),
        (aliases > 0 and (" (+%d lowercase alias)"):format(aliases) or "")
            .. (replaced > 0 and (" (+%d overlay override)"):format(replaced) or "")
    ))
end

local all_icons = {}
for _, category in ipairs(categories) do
    for key in pairs(merged[category.field]) do
        all_icons[key] = true
    end
end

-- filetypes: upstream first, the local table (already material-aware) on top.
-- Entries whose icon key does not exist are dropped so the shipped table is
-- self-consistent.
local base_filetypes = load_table(base_icons .. "/filetypes.lua")
local local_filetypes = load_table(repo .. "/lua/nvim-web-devicons/filetypes.lua")
local filetypes, dropped = {}, {}
for ft, icon_key in pairs(merge(base_filetypes, local_filetypes)) do
    if all_icons[icon_key] then
        filetypes[ft] = icon_key
    else
        dropped[#dropped + 1] = ft
    end
end
outputs[repo .. "/lua/nvim-web-devicons/filetypes.lua"] = render_filetypes(
    filetypes,
    ("generated by %s from nvim-web-devicons + local filetypes; do not edit"):format(SCRIPT)
)
print(("  %-32s %4d base + %4d local   = %4d"):format("filetypes.lua", count(base_filetypes), count(local_filetypes), count(filetypes)))
if #dropped > 0 then
    table.sort(dropped)
    print(("note: dropped %d dangling filetype(s) inherited from upstream: %s"):format(
        #dropped,
        table.concat(dropped, ", ", 1, math.min(#dropped, 8))
    ))
end

-- Highlight groups are derived from `name`; two entries sharing a name keep
-- only the last color applied, so surface real collisions. Iterate in sorted
-- order so the report is stable between runs.
local by_name, collisions = {}, {}
for _, category in ipairs(categories) do
    local tbl = merged[category.field]
    for _, key in ipairs(sorted_keys(tbl)) do
        local e = tbl[key]
        local list = by_name[e.name] or {}
        list[#list + 1] = { key = key, icon = e.icon, color = e.color }
        by_name[e.name] = list
    end
end
for name, list in pairs(by_name) do
    if #list > 1 then
        local variants = {}
        for _, item in ipairs(list) do
            variants[item.icon .. "\0" .. item.color] = true
        end
        local distinct = 0
        for _ in pairs(variants) do
            distinct = distinct + 1
        end
        if distinct > 1 then
            local keys = {}
            for _, item in ipairs(list) do
                keys[#keys + 1] = item.key
            end
            collisions[#collisions + 1] = ("%s (%s)"):format(name, table.concat(keys, ", "))
        end
    end
end
if #collisions > 0 then
    table.sort(collisions)
    print(("warning: %d highlight-name collision(s): %s"):format(
        #collisions,
        table.concat(collisions, ", ", 1, math.min(#collisions, 6))
    ))
end

local changed = {}
for path, data in pairs(outputs) do
    local current = read_file(path)
    if current ~= data then
        changed[#changed + 1] = path
        if not opts.check then
            local ok, err = write_file(path, data)
            if not ok then
                fail(("cannot write %s: %s"):format(path, tostring(err)))
            end
        end
    end
end
table.sort(changed)

if temp_dir and not opts.keep_temp then
    os.execute("rm -rf " .. shquote(temp_dir))
end

if opts.check then
    if #changed > 0 then
        print(("stale: %d file(s) differ; run `lua %s`"):format(#changed, SCRIPT))
        for _, path in ipairs(changed) do
            print("  " .. path)
        end
        os.exit(1)
    end
    print("up to date")
    return
end

if #changed == 0 then
    print("no changes")
else
    print(("wrote %d file(s)"):format(#changed))
    for _, path in ipairs(changed) do
        print("  " .. path)
    end
end
