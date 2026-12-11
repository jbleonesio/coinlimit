# coinlimit

In MAME, the coin button never runs out: you can keep coining up until you
reach the end, and most arcade games lose much of their challenge. coinlimit
gives each player a fixed number of coins per game session, like the pocket
money you brought to the arcade. Once a player has used them up, their coin
button does nothing until the game is restarted. This brings back the stakes
of the original cabinets, for home arcade cabinets and party setups. 🕹️👾

![Metal Slug with a limit of 10 coins: "Player 1: 4 coins left out of 10"](coinlimit-mslug.webp)

- The limit applies per coin slot, which is per player on most boards. On
  boards where the players share their credits, the pool gets the limit times
  the number of coin slots.
- A coin only counts if the game takes it: while the game locks its coin
  slots (some boards do for several seconds at power-on), the coin is refused
  with "Coins not accepted yet", like a real coin mechanism returning it.
- Hotkey combinations using the coin button of a gamepad (Select+Start to
  quit, for example) do not insert a coin, and the game does not see the
  other button.
  In RetroArch, when the coin button is also the "Hotkey Enable" button, raise
  `input_hotkey_block_delay` (600 frames, say): with its default of 5 frames,
  lr-mame stops seeing the gamepad while the button is still held, and every
  combination inserts a coin.
- Only the coin inputs are limited: the service coin (Service 1, key 9 by
  default) still gives credits.
- Works with the [coindrop](https://github.com/TVsIan/coindrop) plugin: it
  only plays a sound for the coins that go in.

Written for [Batocera](https://batocera.org), which includes it since
[batocera.linux#17685](https://github.com/batocera-linux/batocera.linux/pull/17685)
(after Batocera 44): set COIN LIMIT PLUGIN in the advanced options of the mame
and neogeo systems, or of a game, with MAME or lr-mame. Batocera builds both
with the patch below.

## Requirements

The plugin blocks the physical coin inputs through `field.live.lockout`, which
MAME's Lua API does not expose yet. Build MAME (or lr-mame) with
[mame-lua-ioport-field-lockout.patch](patches/mame-lua-ioport-field-lockout.patch),
a one-line change, sent upstream as
[mame#17135](https://github.com/mamedev/mame/pull/17135):

```sh
patch -p1 -d <MAME source> < patches/mame-lua-ioport-field-lockout.patch
```

Without it, the plugin cannot limit anything: it leaves the coin inputs alone
and says so on screen ("Coin limit unavailable") and in the log.

## Usage

Clone this repository as `plugins/coinlimit` in MAME (or copy `init.lua` and
`plugin.json` there), and turn the plugin on (`-plugin coinlimit`, or in the
Plugins menu). Then set the limit in Plugin Options > Coin Limit: it applies
from the next game session, so that it cannot be raised during a game. The
setting is kept in `<homepath>/coinlimit/plugin.cfg`, which a frontend can
also write:

```json
{ "limit": 2 }
```

## Tests

```sh
sudo tests/run-tests.sh <games folder> [game...]
```

Runs the plugin of this repository with a limit of 2 coins per coin slot on
every game of the folder (ROM sets and the BIOS sets they need), in standalone
MAME and, when found, lr-mame. Coins are inserted with virtual gamepads
(uinput, hence root), and the coins the game accepts are read from its own
counters in RAM. These counters are found automatically the first time a game
is tested, and kept in `tests/counters.txt`. A last test checks, in one MAME
process, the length of a coin with `-coin_impulse`, a coin inserted as MAME is
paused, and that the coins are kept over a hard reset but not for another
game. With a MAME that lacks the patch, the limit cannot be tested: only what
the plugin then does is (exit code 3). ROMs are not included; gridlee,
looping, robby and alienar can be downloaded from
[mamedev.org](https://www.mamedev.org/roms/).

## License

BSD-3-Clause, see [LICENSE](LICENSE).
