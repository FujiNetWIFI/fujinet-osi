-- c1pbasic.lua -- drives a MAME Challenger 1P from a scenario's step lines and prints a
-- verdict. fujinet-firmware's pico/osic1p/emu/c1ptext.lua, with memory steps added for
-- FujiNet BASIC's tests.
--
-- The steps file is $C1P_STEPS: lines starting with ';' are run.sh's, the rest are
--   config PORT FIELD VALUE   set a configuration switch before the first frame
--   wait TEXT [SECS]          until the screen shows TEXT (default 30 emulated seconds)
--   type TEXT                 post keys; \r is RETURN
--   drain                     until every posted key is in (before a key step)
--   key NAME [SECS]           hold a key by its port field name for SECS (default 0.2)
--   sleep SECS
--   must TEXT                 the screen shows TEXT now
--   dump                      print the screen
--   cmpmem HEXADDR FILE        memory from HEXADDR holds FILE
--   reset                     a soft reset: the machine starts over, the card keeps what it saved
--   d800 HEXVALUE             the last byte written to $D800 is HEXVALUE (bit 0: 48x12, bit 1: color)
--   cmd TEXT [SECS]           type TEXT and RETURN, then wait until the keys are all in and
--                             the last line on the screen is the prompt again
--   prompt TEXT               the prompt cmd waits for (default Ok; A* for the DOS)
--   line TEXT                 a line on the screen is TEXT, trailing spaces aside
--   nolinewith TEXT           no line on the screen has TEXT in it
--   chord NAME+NAME [SECS]    hold keys together (CTRL+C)
--   signal NAME               make the file $C1P_OUT/NAME (rig.sh acts on it)
--   peek HEXADDR HEXBYTE...   memory from HEXADDR holds the bytes (?? matches any)
--   savemem HEXADDR HEXLEN FILE   memory to FILE
--   shot FILE                 $D000-$D3FF and the last $D800 value: a screen for the
--                             OSI manuals' osiscreen() (fujinet-manuals osic1p/common/osi.typ)
--   stackmark                 note page 1's writes from now on...
--   stacklow HEXADDR          ...and FAIL if one went below HEXADDR
--   pass                      print the verdict and exit ($C1P_KEEP=1: and keep running)
-- TEXT is matched exactly; quotes around it are dropped, and \" inside is a quote.
-- The screen is read as a TV shows it, by the last $D800 (24x24 or 48x12), and TEXT
-- may also run across the window's rows.

-- A soft reset runs this script again: the run in progress carries on.
if C1PTEXT_RUNNING then
    return
end
C1PTEXT_RUNNING = true

local steps = {}
local path = os.getenv("C1P_STEPS")
if path then
    for line in io.lines(path) do
        if not line:match("^%s*;") and line:match("%S") then
            table.insert(steps, line)
        end
    end
end

local machine = manager.machine
local program = machine.devices[":m6502"].spaces["program"]
local step_idx = 1
local step_start = nil
local held_field = nil
local held_fields = nil
local held_until = 0
local verdict_given = false
local wide = false -- $D800 bit 0: 64 x 16
stack_low = 0x200
local last_d800 = 0

C1PTEXT_D800 = program:install_write_tap(0xD800, 0xD800, "c1ptext_d800",
    function(offset, data, mask)
        wide = (data & 1) ~= 0
        last_d800 = data
    end)

local function now_secs()
    return machine.time:as_double()
end

-- The screen as a C1P's TV shows it: 24 rows of 24 from row 4, column 5 of rows of
-- 32, or, with $D800 bit 0 set, 12 rows of 48 from row 2, column 11 of rows of 64.
-- (FujiNet BASIC's install sets OS-65D's window to exactly that.)
local function screen_lines()
    local stride, row0, col0, width, height = 32, 4, 5, 24, 24
    if wide then
        stride, row0, col0, width, height = 64, 2, 11, 48, 12
    end
    local lines = {}
    for row = row0, row0 + height - 1 do
        local chars = {}
        for col = col0, col0 + width - 1 do
            local byte = program:read_u8(0xD000 + row * stride + col)
            if byte < 0x20 or byte > 0x7E then
                byte = 0x20
            end
            chars[#chars + 1] = string.char(byte)
        end
        lines[#lines + 1] = table.concat(chars)
    end
    return lines
end

local function screen_text()
    return table.concat(screen_lines(), "\n")
end

local function dump()
    print("---- screen at " .. string.format("%.2f", now_secs()) .. " s ----")
    for _idx, line in ipairs(screen_lines()) do
        print("|" .. line .. "|")
    end
    io.stdout:flush()
end

-- The window run together, so a line OS-65D wrapped still matches.
local function window_text()
    return table.concat(screen_lines())
end

-- The last line on the screen with anything on it.
local function last_line()
    local lines = screen_lines()
    for idx = #lines, 1, -1 do
        local line = lines[idx]:gsub("%s+$", "")
        if line ~= "" then
            return line
        end
    end
    return ""
end

local prompt = "Ok"
local cmd_posted = false
local prompt_since = nil

local function shows(text)
    return screen_text():find(text, 1, true) ~= nil or window_text():find(text, 1, true) ~= nil
end

local function finish(passed, why)
    if verdict_given then
        return
    end
    verdict_given = true
    if not passed then
        dump()
    end
    print("VERDICT " .. (passed and "PASS" or "FAIL") .. (why and (" " .. why) or ""))
    io.stdout:flush()
    if os.getenv("C1P_KEEP") ~= "1" then
        machine:exit()
    end
end

local function unquote(text)
    return (text:gsub('^"(.*)"$', "%1"):gsub("\\r", "\r"):gsub('\\"', '"'))
end

-- Splits `verb rest`, and a trailing number off rest when `numbered`.
local function parse(line, numbered)
    local verb, rest = line:match("^%s*(%S+)%s*(.-)%s*$")
    local secs = nil
    if numbered then
        local body, num = rest:match('^(.-)%s+([%d%.]+)$')
        if body and (body:match('"$') or not rest:match('^"')) then
            rest, secs = body, tonumber(num)
        end
    end
    return verb, unquote(rest), secs
end

local function find_field(name)
    for _tag, port in pairs(machine.ioport.ports) do
        local field = port.fields[name]
        if field then
            return field
        end
    end
    return nil
end

-- config lines apply before the machine runs.
local remaining = {}
for _idx, line in ipairs(steps) do
    local verb, rest = line:match("^%s*(%S+)%s*(.-)%s*$")
    if verb == "config" then
        local port_tag, field_name, value = rest:match('^(%S+)%s+"(.-)"%s+(%S+)$')
        local port = machine.ioport.ports[port_tag]
        local field = port and port.fields[field_name]
        if field then
            field.user_value = tonumber(value)
        else
            print("c1ptext: no field " .. tostring(port_tag) .. " " .. tostring(field_name))
        end
    else
        remaining[#remaining + 1] = line
    end
end
steps = remaining

local function run_step()
    local line = steps[step_idx]
    if not line then
        finish(true, "steps done")
        return
    end
    local verb, text, secs = parse(line, true)
    if verb == "peek" or verb == "savemem" or verb == "stacklow" or verb == "cmpmem"
        or verb == "line" or verb == "must" then
        verb, text = parse(line, false)
    end
    local tnow = now_secs()
    if not step_start then
        step_start = tnow
    end
    local advance = false
    if verb == "wait" then
        if shows(text) then
            advance = true
        elseif tnow - step_start > (secs or 30) then
            finish(false, "timeout waiting for " .. text)
            return
        end
    elseif verb == "line" then
        local found = false
        for _idx, row in ipairs(screen_lines()) do
            if row:gsub("%s+$", "") == text then
                found = true
                break
            end
        end
        if not found then
            finish(false, "no line " .. text)
            return
        end
        advance = true
    elseif verb == "nolinewith" then
        for _idx, row in ipairs(screen_lines()) do
            if row:find(text, 1, true) then
                finish(false, "a line has " .. text)
                return
            end
        end
        advance = true
    elseif verb == "chord" then
        if not held_fields then
            held_fields = {}
            for name in text:gmatch("[^+]+") do
                local field = find_field(name)
                if not field then
                    finish(false, "no key " .. name)
                    return
                end
                field:set_value(1)
                held_fields[#held_fields + 1] = field
            end
            held_until = tnow + (secs or 0.5)
        elseif tnow >= held_until then
            for _idx, field in ipairs(held_fields) do
                field:clear_value()
            end
            held_fields = nil
            advance = true
        end
    elseif verb == "signal" then
        local out = io.open((os.getenv("C1P_OUT") or ".") .. "/" .. text, "w")
        out:close()
        advance = true
    elseif verb == "prompt" then
        prompt = text
        advance = true
    elseif verb == "cmd" then
        if not cmd_posted then
            machine.natkeyboard:post(text .. "\r")
            cmd_posted = true
        elseif machine.natkeyboard.empty and tnow - step_start > 0.5 and last_line() == prompt then
            -- the prompt a second on end: keys typed the moment it shows can be lost
            prompt_since = prompt_since or tnow
            if tnow - prompt_since >= 1.0 then
                cmd_posted = false
                prompt_since = nil
                advance = true
            end
        else
            prompt_since = nil
            if tnow - step_start > (secs or 120) then
                finish(false, "no prompt after " .. text)
                return
            end
        end
    elseif verb == "drain" then
        advance = machine.natkeyboard.empty and tnow - step_start > 0.2
    elseif verb == "type" then
        machine.natkeyboard:post(text)
        advance = true
    elseif verb == "key" then
        if not held_field then
            held_field = find_field(text)
            if not held_field then
                finish(false, "no key " .. text)
                return
            end
            held_field:set_value(1)
            held_until = tnow + (secs or 0.2)
        elseif tnow >= held_until then
            held_field:clear_value()
            held_field = nil
            advance = true
        end
    elseif verb == "sleep" then
        advance = tnow - step_start >= (tonumber(text) or 0)
    elseif verb == "must" then
        if not shows(text) then
            finish(false, "screen lacks " .. text)
            return
        end
        advance = true
    elseif verb == "dump" then
        dump()
        advance = true
    elseif verb == "cmpmem" then
        local addr, file = text:match("^(%x+)%s+(%S+)$")
        local blob = io.open(file, "rb"):read("a")
        local base = tonumber(addr, 16)
        for idx = 1, #blob do
            local have = program:read_u8(base + idx - 1)
            if have ~= blob:byte(idx) then
                finish(false, string.format("memory %04X is %02X, %s has %02X", base + idx - 1,
                    have, file, blob:byte(idx)))
                return
            end
        end
        advance = true
    elseif verb == "peek" then
        local addr, bytes = text:match("^(%x+)%s+(.+)$")
        if not addr then
            finish(false, "bad step " .. line)
            return
        end
        local here = tonumber(addr, 16)
        for byte in bytes:gmatch("%S+") do
            local have = program:read_u8(here)
            if byte ~= "??" and have ~= tonumber(byte, 16) then
                finish(false, string.format("memory %04X is %02X, not %s", here, have, byte))
                return
            end
            here = here + 1
        end
        advance = true
    elseif verb == "savemem" then
        local addr, len, file = text:match("^(%x+)%s+(%x+)%s+(%S+)$")
        if not addr then
            finish(false, "bad step " .. line)
            return
        end
        local out = io.open(file, "wb")
        local base = tonumber(addr, 16)
        for idx = 0, tonumber(len, 16) - 1 do
            out:write(string.char(program:read_u8(base + idx)))
        end
        out:close()
        advance = true
    elseif verb == "shot" then
        local out = io.open(text, "wb")
        for idx = 0, 0x3FF do
            out:write(string.char(program:read_u8(0xD000 + idx)))
        end
        out:write(string.char(last_d800))
        out:close()
        advance = true
    elseif verb == "stackmark" then
        stack_low = 0x200
        if not C1PBASIC_STACK then
            C1PBASIC_STACK = program:install_write_tap(0x0100, 0x01FF, "c1pbasic_stack",
                function(offset, data, mask)
                    if offset < stack_low then
                        stack_low = offset
                    end
                end)
        end
        advance = true
    elseif verb == "stacklow" then
        local floor = tonumber(text, 16)
        print(string.format("stack: lowest page 1 write %04X", stack_low))
        if stack_low < floor then
            finish(false, string.format("page 1 written at %04X, below %04X", stack_low, floor))
            return
        end
        advance = true
    elseif verb == "d800" then
        local want = tonumber(text, 16)
        if last_d800 ~= want then
            finish(false, string.format("$D800 is %02X, not %02X", last_d800, want))
            return
        end
        advance = true
    elseif verb == "reset" then
        wide = false
        last_d800 = 0
        machine:soft_reset()
        advance = true
    elseif verb == "pass" then
        finish(true)
        return
    else
        finish(false, "bad step " .. line)
        return
    end
    if advance then
        step_idx = step_idx + 1
        step_start = nil
    end
end

-- $C1P_TRACE names a file that gets every CPU access to $C000-$C011, with runs of
-- the same access collapsed into one line and a count, so polling loops stay short.
local trace_path = os.getenv("C1P_TRACE")
if trace_path == "" then
    trace_path = nil
end
if trace_path then
    local trace_file = io.open(trace_path, "w")
    local pc_state = machine.devices[":m6502"].state["PC"]
    local last_key = nil
    local repeats = 0
    local function note(kind, offset, data)
        local key = string.format("%s %04X %02X", kind, offset, data)
        if key == last_key then
            repeats = repeats + 1
            return
        end
        if last_key then
            trace_file:write(string.format("%s x%d\n", last_key, repeats))
        end
        last_key = key
        repeats = 1
        trace_file:write(string.format("@%.6f pc=%04X\n", now_secs(), pc_state.value))
    end
    C1PTRACE_READ = program:install_read_tap(0xC000, 0xC011, "c1ptrace_read",
        function(offset, data, mask)
            note("R", offset, data)
        end)
    C1PTRACE_WRITE = program:install_write_tap(0xC000, 0xC011, "c1ptrace_write",
        function(offset, data, mask)
            note("W", offset, data)
        end)
    C1PTRACE_STOP = emu.add_machine_stop_notifier(function()
        if last_key then
            trace_file:write(string.format("%s x%d\n", last_key, repeats))
        end
        trace_file:close()
    end)
end

-- $C1P_WATCH=HEXADDR prints the PC of every write there.
local watch = os.getenv("C1P_WATCH")
if watch and watch ~= "" then
    local pc_state = machine.devices[":m6502"].state["PC"]
    local addr = tonumber(watch, 16)
    C1PWATCH = program:install_write_tap(addr, addr, "c1pwatch", function(offset, data, mask)
        print(string.format("watch: %04X <- %02X at pc=%04X t=%.4f", offset, data, pc_state.value,
            now_secs()))
    end)
end

C1PTEXT_FRAME = emu.add_machine_frame_notifier(run_step)
