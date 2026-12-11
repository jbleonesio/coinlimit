-- license:BSD-3-Clause
-- copyright-holders:Jean-Baptiste Leonesio

-- Second test of the coinlimit plugin, run by run-tests.sh in standalone MAME
-- with a limit of 2 coins and -coin_impulse 10, over three machines of the
-- same MAME process (the script is run again by each of them, the stage is
-- kept in the file COINLIMIT_TEST_STAGE):
--   1. the game: a coin lasts the whole impulse, also when MAME is paused
--      meanwhile, and the limit applies;
--   2. the game after a hard reset: its coins are still used up;
--   3. the game COINLIMIT_TEST_OTHER: a new game session, with the limit
--      written meanwhile in plugin.cfg (100, checked by run-tests.sh).

local IMPULSE = 10
local BOOT_LIMIT = 60   -- seconds after power-on by which a coin must go in

local T = dofile(os.getenv('COINLIMIT_TEST_DIR') .. '/common.lua')
local m = manager.machine
local stage_path = assert(os.getenv('COINLIMIT_TEST_STAGE'), 'COINLIMIT_TEST_STAGE not set')
local other = assert(os.getenv('COINLIMIT_TEST_OTHER'), 'COINLIMIT_TEST_OTHER not set')
local coin = assert(T.coins()[1], 'no Coin 1 in this game')

-- the stage reached, and the failures of the stages before
local stage = 1
local f = io.open(stage_path)
if f then
	stage, T.failures = f:read('n', 'n')
	f:close()
end
local function next_stage()
	local file = assert(io.open(stage_path, 'w'))
	file:write(stage + 1, ' ', T.failures, '\n')
	file:close()
	return 'next machine'
end

-- frames the game sees Coin 1; frames go on while MAME is paused, not the game
local on = 0
local function listen()
	if not m.paused and T.active(coin) then on = on + 1 end
end

-- Select on pad 1; returns the frames the game then sees the coin. pause:
-- MAME is paused for a while as soon as the game sees the coin.
local function press(pause)
	on = 0
	T.pad(1, 'SELECT', true)
	assert(T.wait_until(function() return T.pressed(coin) end, 3000), 'pad 1 not seen as Coin 1')
	T.frames(3)
	T.pad(1, 'SELECT', false)
	T.wait_until(function() return not T.pressed(coin) end, 3000)
	if pause and T.wait_until(function() return on > 0 end, 30) then
		emu.pause()
		T.frames(40)
		emu.unpause()
	end
	T.frames(IMPULSE + 40)
	return on
end

-- Coin 1 every 2 seconds from power-on until a coin goes in
local function first_coin()
	while m.time:as_double() <= BOOT_LIMIT do
		local t = m.time:as_double()
		local seen = press()
		if seen > 0 then return seen end
		T.seconds(t + 2)
	end
	return 0
end

T.start(function()
	if stage == 1 then
		local seen = first_coin()
		T.check(string.format('a coin is accepted within %d s', BOOT_LIMIT), seen > 0)
		if seen == 0 then return end
		T.check(string.format('the game sees a coin for its impulse of %d frames', IMPULSE), seen == IMPULSE, seen .. ' frames')
		seen = press(true)
		T.check('and a coin inserted as MAME is paused too', seen == IMPULSE, seen .. ' frames')
		seen = press()
		T.check('Coin 1 over the limit is refused', seen == 0, seen .. ' frames')
		m:hard_reset()
		return next_stage()
	elseif stage == 2 then
		T.seconds(35)   -- past the board's self test
		local seen = press()
		T.check('Coin 1 is still refused after a hard reset', seen == 0, seen .. ' frames')
		-- the limit of the next game session
		local path = m.options.entries.homepath:value():match('[^;]+') .. '/coinlimit/plugin.cfg'
		local file = assert(io.open(path, 'w'))
		file:write('{ "limit": 100 }')
		file:close()
		emu.start(other)
		return next_stage()
	else
		T.check('Coin 1 is accepted again in another game', first_coin() > 0)
	end
end, listen)
