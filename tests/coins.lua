-- license:BSD-3-Clause
-- copyright-holders:Jean-Baptiste Leonesio

-- Automatic test of the coinlimit plugin, run by run-tests.sh with a limit
-- of 2 coins per coin slot. The coin buttons are pressed on virtual gamepads
-- (pads.py, one per coin slot, Select mapped to the coin input), so the
-- plugin is tested as shipped. The coins accepted are read from the game's
-- own counters in RAM, given by its line of COINLIMIT_TEST_COUNTERS
-- (counters.txt, or what find-counters.lua found).

local LIMIT = 2
local BOOT_LIMIT = 60   -- seconds after power-on by which a coin must go in

local T = dofile(os.getenv('COINLIMIT_TEST_DIR') .. '/common.lua')
local m = manager.machine
local say, check, frames, seconds, wait_until, pad = T.say, T.check, T.frames, T.seconds, T.wait_until, T.pad

-- the game's line of counters.txt: "<game> key=value ..."
local function settings(path, name)
	for line in io.lines(path) do
		local g, rest = line:gsub('#.*', ''):match('^(%S+)%s+(.-)%s*$')
		if g == name then
			local t = {}
			for k, v in rest:gmatch('([%w_]+)=(%S+)') do
				if k == 'cpu' then
					t.cpu = v
				else
					local list = {}
					for x in v:gmatch('[^,]+') do table.insert(list, (assert(tonumber(x), 'bad value in: ' .. line))) end
					t[k] = (k == 'slots' or k == 'base') and list or list[1]
				end
			end
			assert(t.slots or t.shared, 'no counter in: ' .. line)
			return t
		end
	end
end
local game = assert(settings(assert(os.getenv('COINLIMIT_TEST_COUNTERS'), 'COINLIMIT_TEST_COUNTERS not set'),
	emu.romname()), 'no counters for ' .. emu.romname())
local sp = m.devices[game.cpu or ':maincpu'].spaces['program']

-- coin slots tested: the ones with a counter, or the ones the game credits
-- (4 at most) when the credits are shared
local coin_fields, nslots = T.coins(), 0
for n = 1, game.slots and #game.slots or game.coin_slots or 4 do
	if coin_fields[n] then nslots = n end
end

local function counter(addr, base)
	local v = sp:read_u8(addr)
	if game.bcd == 1 then v = (v >> 4) * 10 + (v & 15) end
	return (v - (base or 0)) // (game.per_coin or 1)
end
-- coins the game has accepted on each tested slot ("shared": the pool)
local function accepted()
	local t, base = {}, game.base or {}
	if game.slots then
		for n = 1, nslots do t[n] = counter(game.slots[n], base[n]) end
	else
		t.shared = counter(game.shared, base[1])
	end
	return t
end
local function same(a, b)
	for k, v in pairs(a) do if b[k] ~= v then return false end end
	return true
end
local function show(t)
	if t.shared then return 'shared ' .. t.shared end
	local s = {}
	for n = 1, nslots do s[n] = tostring(t[n]) end
	return table.concat(s, '+')
end

-- the game's other inputs of pad 1, and the frames it sees one of them used
local pad1, used = {}, 0
for _, port in pairs(m.ioport.ports) do
	for _, field in pairs(port.fields) do
		local coin = (m.ioport:input_type_to_token(field.type) or ''):match('^COIN%d+$')
		if not coin and not field.is_analog and m.input:seq_to_tokens(field:input_seq('standard')):find('JOYCODE_1_') then
			table.insert(pad1, { port = port, field = field })
		end
	end
end

-- What coindrop hears: coin activity seen when reading the input ports.
local heard = 0
local function listen()
	for _, c in ipairs(pad1) do
		if T.active(c) then used = used + 1; break end
	end
	for _, c in pairs(coin_fields) do
		local active = T.active(c)
		if active and not c.last then heard = heard + 1 end
		c.last = active
	end
end

local function coin_pressed(n) return T.pressed(coin_fields[n]) end
-- Select on pad n, held for hold frames; with is another button pressed
-- meanwhile, for 200 ms (not read here, that would update it for the plugin
-- too). Checks the game gets nothing while the button is down, unless
-- booting (its RAM is not set up yet).
local function press(n, hold, with, booting)
	local before = accepted()
	pad(n, 'SELECT', true)
	if not wait_until(function() return coin_pressed(n) end, 3000) then
		check(string.format('pad %d seen as Coin %d', n, n), false, 'no press after 3000 frames')
		pad(n, 'SELECT', false)
		return
	end
	if with then
		pad(n, with, true)
		T.realtime(200)
		pad(n, with, false)
		T.realtime(100)
	end
	frames(hold)
	if not booting then
		check(string.format('Coin %d held: the game gets nothing', n), same(before, accepted()),
			string.format('%s -> %s', show(before), show(accepted())))
	end
	pad(n, 'SELECT', false)
	wait_until(function() return not coin_pressed(n) end, 3000)
end

-- the game's counters must become want (a table like accepted())
local function expect(what, want)
	local ok = wait_until(function() return same(want, accepted()) end, 240)
	frames(30)   -- and stay so
	check(string.format('%s: %s', what, show(want)), ok and same(want, accepted()),
		'the game has ' .. show(accepted()))
end

local function add(t, n)
	local r = {}
	for k, v in pairs(t) do r[k] = v end
	if r.shared then r.shared = r.shared + 1 else r[n] = r[n] + 1 end
	return r
end

local function zeros()
	local t = { shared = not game.slots and 0 or nil }
	for n = 1, game.slots and nslots or 0 do t[n] = 0 end
	return t
end

T.start(function()
	check(string.format('%d coin slot(s) tested', nslots), nslots > 0)
	-- Coin 1 every 2 seconds from power-on until a coin goes in: refused by the
	-- plugin or the game while the board starts up, then credited, never lost
	local sent, refused, want = 0, 0, nil
	while sent == 0 do
		local t = m.time:as_double()
		if t > BOOT_LIMIT then
			check(string.format('a coin is accepted within %d s', BOOT_LIMIT), false, refused .. ' refused')
			return
		end
		local before = heard
		press(1, 6, nil, true)
		frames(20)   -- the plugin's pulse
		if heard > before then
			sent = 1
			want = add(zeros(), 1)   -- counted from 0 once the game is set up
			local ok = wait_until(function() return same(want, accepted()) end, 600)
			frames(30)
			check(string.format('first coin accepted after %.1f s (%d refused before) is credited', t, refused),
				ok and same(want, accepted()), 'the game has ' .. show(accepted()))
		else
			refused = refused + 1
			seconds(t + 2)
		end
	end
	for n = 1, nslots do
		local left = LIMIT - ((n == 1 and sent) or 0)
		if n == 2 then
			-- the second press comes during the first coin: it waits for its turn
			press(n, 3); press(n, 3, nil, true)   -- the first coin goes in meanwhile
			want = add(add(want, n), n); left = left - 2; sent = sent + 2
			expect(string.format('Coin %d pressed twice in a row inserts two coins', n), want)
		elseif n > 1 then
			press(n, 60)
			want = add(want, n); left = left - 1; sent = sent + 1
			expect(string.format('Coin %d inserts a coin', n), want)
		else
			-- a button no game uses (others may start the game)
			press(n, 10, 'HOTKEY')
			expect('hotkey combination (Select+Hotkey) inserts nothing', want)
			-- a button of the game: it must not get it
			used = 0
			press(n, 10, 'A')
			expect('hotkey combination (Select+A) inserts nothing', want)
			check('and the game does not see button A', used == 0, used .. ' frames')
			if os.getenv('COINLIMIT_TEST_KEYBOARD') then
				-- what frontends send for a gamepad hotkey (MAME without a
				-- window gets no key: only tested in lr-mame)
				press(n, 10, 'KEY')
				expect('hotkey combination sent as a key press (Select, then F13) inserts nothing', want)
			end
		end
		while left > 0 do
			press(n, 6)
			want = add(want, n); left = left - 1; sent = sent + 1
			expect(string.format('Coin %d inserts its last coin', n), want)
		end
		press(n, 6)
		frames(120)
		expect(string.format('Coin %d over the limit is refused', n), want)
	end
	check(string.format('coindrop hears the %d coin(s) inserted', sent), heard == sent, 'heard ' .. heard)
	-- last, as it may start the game
	used = 0
	pad(1, 'A', true); T.realtime(200); pad(1, 'A', false)
	frames(10)
	if #pad1 == 0 or used == 0 then
		say('info button A is not an input of this game: not seen blocked')
	else
		check('button A alone is seen by the game', used > 0)
	end
end, listen)
