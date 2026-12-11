-- license:BSD-3-Clause
-- copyright-holders:Jean-Baptiste Leonesio

-- Shared by the test scripts run-tests.sh gives to MAME (coins.lua,
-- sessions.lua, unpatched.lua): the result file, the virtual gamepads, the
-- coin inputs and the waits. Loaded with dofile, from COINLIMIT_TEST_DIR.
-- The results are "ok ..." / "FAIL ..." lines added to COINLIMIT_TEST_RESULT,
-- then a final "PASS" or "FAIL".

local T = { failures = 0 }
local m = manager.machine
local out = assert(io.open(assert(os.getenv('COINLIMIT_TEST_RESULT'), 'COINLIMIT_TEST_RESULT not set'), 'a'))
local pads = assert(io.open(assert(os.getenv('COINLIMIT_TEST_PADS'), 'COINLIMIT_TEST_PADS not set'), 'a'))

function T.say(s) out:write(s .. '\n'); out:flush() end

function T.check(what, cond, detail)
	if cond then
		T.say('ok   ' .. what)
	else
		T.failures = T.failures + 1
		T.say('FAIL ' .. what .. (detail and (' (' .. detail .. ')') or ''))
	end
end

-- coin slot number -> its input
function T.coins()
	local coins = {}
	for _, port in pairs(m.ioport.ports) do
		for _, field in pairs(port.fields) do
			local n = tonumber((m.ioport:input_type_to_token(field.type) or ''):match('^COIN(%d+)$'))
			if n then coins[n] = { port = port, field = field, last = false } end
		end
	end
	return coins
end

-- the game sees the coin input active (what coindrop listens to)
function T.active(c)
	return (c.port:read() & c.field.mask) ~= (c.field.defvalue & c.field.mask)
end

-- the coin button is down, for MAME
function T.pressed(c)
	return m.input:seq_pressed(c.field:input_seq('standard'))
end

function T.frames(n) for _ = 1, n do coroutine.yield() end end

-- real time: without a screen, MAME runs faster than real time
function T.realtime(ms)
	local t = emu.osd_ticks() + emu.osd_ticks_per_second() * ms // 1000
	while emu.osd_ticks() < t do coroutine.yield() end
end

-- until the emulated time t, in seconds
function T.seconds(t) while m.time:as_double() < t do coroutine.yield() end end

function T.wait_until(cond, n)
	for _ = 1, n do
		if cond() then return true end
		coroutine.yield()
	end
	return cond()
end

-- a button of the virtual gamepad n (pads.py): SELECT is its coin button
function T.pad(n, button, down)
	pads:write(string.format('%d %s %d\n', n, button, down and 1 or 0))
	pads:flush()
end

-- Runs the test, a coroutine resumed on every frame after each_frame. A test
-- that returns 'next machine' has asked for a reset or another game, and goes
-- on when MAME runs its script again; otherwise the result is written and MAME
-- exits (in lr-mame, which crashes on that, run-tests.sh stops RetroArch).
function T.start(run, each_frame)
	local over = false
	local co = coroutine.wrap(function()
		local ok, res = pcall(run)
		if not ok then T.check('test script', false, tostring(res)) end
		for n = 1, 4 do T.pad(n, 'SELECT', false); T.pad(n, 'HOTKEY', false) end
		T.pad(1, 'KEY', false)
		pads:close()
		if ok and res == 'next machine' then
			out:close()
		else
			T.say(T.failures == 0 and 'PASS' or 'FAIL')
			out:close()
			if not os.getenv('COINLIMIT_TEST_NO_EXIT') then m:exit() end
		end
		-- the machine goes away: it must not be used any more
		over = true
		while true do coroutine.yield() end
	end)
	_G.coinlimit_test_sub = emu.add_machine_frame_notifier(function()
		if over then return end
		if each_frame then each_frame() end
		co()
	end)
end

return T
