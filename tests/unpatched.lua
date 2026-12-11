-- license:BSD-3-Clause
-- copyright-holders:Jean-Baptiste Leonesio

-- Test of the coinlimit plugin in a MAME without field.live.lockout, run by
-- run-tests.sh with a limit of 2 coins: the plugin cannot hold the coin inputs
-- back, so it must leave them alone (and say so, which run-tests.sh checks in
-- the log). Three presses of Coin 1 must all reach the game.

local T = dofile(os.getenv('COINLIMIT_TEST_DIR') .. '/common.lua')
local coin = assert(T.coins()[1], 'no Coin 1 in this game')

local on = 0   -- frames the game sees Coin 1
T.start(function()
	for i = 1, 3 do
		on = 0
		T.pad(1, 'SELECT', true)
		assert(T.wait_until(function() return T.pressed(coin) end, 3000), 'pad 1 not seen as Coin 1')
		T.frames(6)
		T.pad(1, 'SELECT', false)
		T.wait_until(function() return not T.pressed(coin) end, 3000)
		T.frames(30)
		T.check(string.format('Coin 1, press %d of 3 with a limit of 2, reaches the game', i), on > 0)
	end
end, function()
	if T.active(coin) then on = on + 1 end
end)
