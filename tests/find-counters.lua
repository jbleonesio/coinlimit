-- license:BSD-3-Clause
-- copyright-holders:Jean-Baptiste Leonesio

-- Finds where a game counts its coins or credits in RAM, for the coinlimit
-- tests. Run without the coinlimit plugin (run-tests.sh does it for a game
-- counters.txt does not list):
--   mame <game> -video none -sound none -nothrottle -noplugins \
--     -autoboot_script find-counters.lua
-- Waits for the boot, inserts two coins in each coin slot (4 at most), waits
-- again, then writes to FIND_OUT a counters.txt line for the game (see that
-- file), or "<game> none", and the candidates as comments. Environment:
-- FIND_OUT (default /tmp/find-counters.txt), FIND_BOOT (seconds to wait for
-- the boot, default 30), FIND_CPU (default :maincpu), FIND_PULSE (seconds a
-- coin is held, default 0.1).

local m = manager.machine
local game = emu.romname()
local out = assert(io.open(os.getenv('FIND_OUT') or '/tmp/find-counters.txt', 'w'))
local BOOT = tonumber(os.getenv('FIND_BOOT') or '30')
local PULSE = tonumber(os.getenv('FIND_PULSE') or '0.1')
local SETTLE = 10    -- seconds without coins at the end: a counter stays put
local MAX_STEP = 4   -- counter step for one coin, at most
local SHOWN = 10     -- candidates listed, per kind
local cpu = os.getenv('FIND_CPU') or ':maincpu'
local sp = assert(m.devices[cpu], 'no CPU ' .. cpu).spaces['program']

-- RAM ranges, and whether they look like video RAM (a credit display)
local VIDEO = { 'gfx', 'vid', 'vram', 'spr', 'obj', 'pal', 'tile', 'text', 'tx', 'char', 'fg', 'bg',
	'scroll', 'layer', 'col' }
local ranges = {}
for _, e in ipairs(sp.map.entries) do
	if e.read.handlertype == 'ram' then
		local share, video = (e.share or ''):lower():gsub('nvram', ''), false
		for _, w in ipairs(VIDEO) do
			if share:find(w, 1, true) then video = true end
		end
		table.insert(ranges, { first = e.address_start, last = e.address_end, video = video })
	end
end

-- coin slots: COIN1 to COIN4, in a row
local slots, nslots = {}, 0
for _, port in pairs(m.ioport.ports) do
	for _, field in pairs(port.fields) do
		local n = tonumber((m.ioport:input_type_to_token(field.type) or ''):match('^COIN(%d+)$'))
		if n and n <= 4 then slots[n] = field end
	end
end
while slots[nslots + 1] do nslots = nslots + 1 end

-- two coins per slot; snapshots before the coins (0), after each coin, and
-- after SETTLE seconds without coins (last)
local order, snaps = {}, {}
for n = 1, nslots do table.insert(order, n); table.insert(order, n) end

local function snapshot()
	local s = {}
	for i, r in ipairs(ranges) do s[i] = sp:read_range(r.first, r.last, 8) end
	return s
end

local FORMATS = {
	{ name = 'bin', conv = function(v) return v end },
	{ name = 'bcd', conv = function(v)
		local hi, lo = v >> 4, v & 15
		if hi < 10 and lo < 10 then return hi * 10 + lo end
	end },
}

-- step added by each slot's coins at a byte: nil unless the two coins of a
-- slot added the same and nothing moved without coins. And the value before.
local function slot_steps(ri, j, conv)
	local v = {}
	for i = 0, #snaps do
		v[i] = conv(snaps[i][ri]:byte(j))
		if not v[i] then return nil end
	end
	if v[#snaps] ~= v[#snaps - 1] then return nil end
	local by = {}
	for i, n in ipairs(order) do
		local d = v[i] - v[i - 1]
		if by[n] == nil then by[n] = d elseif by[n] ~= d then return nil end
	end
	return by, v[0]
end

local shared, per = {}, {}
local function consider(ri, j)
	local r = ranges[ri]
	for _, f in ipairs(FORMATS) do
		local by, base = slot_steps(ri, j, f.conv)
		if by then
			local c = { addr = r.first + j - 1, format = f.name, video = r.video, base = base }
			-- shared: the first slots add the same step, the others nothing
			local step, credited, ok = by[1], 0, by[1] > 0 and by[1] <= MAX_STEP
			for n = 1, nslots do
				if by[n] == step and credited == n - 1 then credited = n
				elseif by[n] ~= 0 then ok = false end
			end
			if ok and credited >= 2 then
				c.step, c.credited = step, credited
				table.insert(shared, c)
			else
				-- per slot: one slot adds a step, the others nothing
				local only
				for n = 1, nslots do
					if by[n] ~= 0 then
						if only ~= nil or by[n] < 0 or by[n] > MAX_STEP then only = false; break end
						only = n
					end
				end
				if only then
					c.step, c.slot = by[only], only
					table.insert(per, c)
				end
			end
		end
	end
end

-- only the bytes that changed between the first and last coin
local function scan()
	local CHUNK = 64
	for ri in ipairs(ranges) do
		local a, z = snaps[0][ri], snaps[#order][ri]
		for k = 1, #a, CHUNK do
			local e = math.min(k + CHUNK - 1, #a)
			if a:sub(k, e) ~= z:sub(k, e) then
				for j = k, e do
					if a:byte(j) ~= z:byte(j) then consider(ri, j) end
				end
			end
		end
	end
end

-- outside video RAM, from 0 (credits, or coins in a new NVRAM), binary,
-- then the lowest address
local function better(x, y)
	if x.video ~= y.video then return not x.video end
	if (x.base == 0) ~= (y.base == 0) then return x.base == 0 end
	if x.format ~= y.format then return x.format == 'bin' end
	return x.addr < y.addr
end

-- one counter for each of the first slots, all of one format and step
local function pick_slots()
	local best = {}
	for _, video in ipairs({ false, true }) do
		for _, zero in ipairs({ true, false }) do
			for _, f in ipairs(FORMATS) do
				for step = 1, MAX_STEP do
					local t = {}
					for n = 1, nslots do
						local c
						for _, x in ipairs(per) do
							if x.slot == n and x.video == video and (x.base == 0 or not zero) and x.format == f.name
									and x.step == step and (not c or better(x, c)) then
								c = x
							end
						end
						if not c then break end
						t[n] = c
					end
					if #t > #best then best = t end
				end
			end
		end
	end
	return best
end

local function settings(cs)
	local addrs, bases, based = {}, {}, false
	for _, c in ipairs(cs) do
		table.insert(addrs, string.format('0x%x', c.addr))
		table.insert(bases, tostring(c.base))
		based = based or c.base ~= 0
	end
	local s = table.concat(addrs, ',')
	if cs[1].step ~= 1 then s = s .. ' per_coin=' .. cs[1].step end
	if cs[1].format == 'bcd' then s = s .. ' bcd=1' end
	if based then s = s .. ' base=' .. table.concat(bases, ',') end
	if cpu ~= ':maincpu' then s = s .. ' cpu=' .. cpu end
	return s
end

local done = false
local function finish(line, comments)
	out:write(line .. '\n')
	for _, l in ipairs(comments) do out:write('# ' .. l .. '\n') end
	out:close()
	done = true
	m:exit()
end

local function analyse()
	scan()
	table.sort(shared, function(x, y)
		if x.credited ~= y.credited then return x.credited > y.credited end
		return better(x, y)
	end)
	table.sort(per, function(x, y)
		if x.slot ~= y.slot then return x.slot < y.slot end
		return better(x, y)
	end)
	local line
	local t = pick_slots()
	if #t > 0 and (#t == nslots or #shared == 0) then
		line = game .. ' slots=' .. settings(t)
	elseif #shared > 0 then
		line = game .. ' shared=' .. settings({ shared[1] })
		if shared[1].credited < nslots then line = line .. ' coin_slots=' .. shared[1].credited end
	else
		line = game .. ' none'
	end
	local comments = { string.format('%d coin slot(s), %d RAM range(s), boot %g s', nslots, #ranges, BOOT) }
	for i, c in ipairs(shared) do
		if i > SHOWN then break end
		table.insert(comments, string.format('shared 0x%x %s step %d from %d, slots 1-%d%s', c.addr, c.format,
			c.step, c.base, c.credited, c.video and ', video RAM' or ''))
	end
	local listed = {}
	for _, c in ipairs(per) do
		listed[c.slot] = (listed[c.slot] or 0) + 1
		if listed[c.slot] <= SHOWN then
			table.insert(comments, string.format('slot%d 0x%x %s step %d from %d%s', c.slot, c.addr, c.format,
				c.step, c.base, c.video and ', video RAM' or ''))
		end
	end
	finish(line, comments)
end

local co = coroutine.wrap(function()
	local function wait(seconds)
		local t = m.time:as_double() + seconds
		while m.time:as_double() < t do coroutine.yield() end
	end
	assert(nslots > 0, 'no coin input')
	wait(BOOT)
	snaps[0] = snapshot()
	for i, n in ipairs(order) do
		slots[n]:set_value(1)
		wait(PULSE)
		slots[n]:clear_value()
		wait(2)
		snaps[i] = snapshot()
	end
	wait(SETTLE)
	snaps[#order + 1] = snapshot()
	analyse()
end)
_G.find_counters_sub = emu.add_machine_frame_notifier(function()
	if done then return end
	local ok, err = pcall(co)
	if not ok then finish(game .. ' none', { 'error: ' .. tostring(err) }) end
end)
