#!/usr/bin/env python3
# license:BSD-3-Clause
# copyright-holders:Jean-Baptiste Leonesio

# Virtual gamepads for the coinlimit tests, so that the plugin sees real
# controller input. usage: pads.py <count> <command file>
# The test script appends "<pad> <button> <0|1>" lines to the command file,
# pad numbers starting at 1; button is one of BUTTONS below, or KEY: a key
# (F13, used by no game) of a virtual keyboard, whatever the pad number.

import os
import sys
import time

from evdev import AbsInfo, UInput
from evdev import ecodes as e

# in key code order, which is the button order seen by SDL and RetroArch:
# A=0 B=1 X=2 Y=3 L=4 R=5 SELECT=6 START=7 HOTKEY=8
BUTTONS = {
    'A': e.BTN_SOUTH,
    'B': e.BTN_EAST,
    'X': e.BTN_NORTH,
    'Y': e.BTN_WEST,
    'L': e.BTN_TL,
    'R': e.BTN_TR,
    'SELECT': e.BTN_SELECT,
    'START': e.BTN_START,
    'HOTKEY': e.BTN_MODE,
}
STICK = AbsInfo(value=0, min=-32768, max=32767, fuzz=16, flat=128, resolution=0)
HAT = AbsInfo(value=0, min=-1, max=1, fuzz=0, flat=0, resolution=0)
CAPS = {
    e.EV_KEY: list(BUTTONS.values()),
    e.EV_ABS: [(e.ABS_X, STICK), (e.ABS_Y, STICK), (e.ABS_HAT0X, HAT), (e.ABS_HAT0Y, HAT)],
}


def main() -> None:
    count, path = int(sys.argv[1]), sys.argv[2]
    pads = [
        UInput(CAPS, name=f'coinlimit test pad {n + 1}', vendor=0x1209, product=0xC010 + n, version=1, bustype=e.BUS_USB)
        for n in range(count)
    ]
    keyboard = UInput({e.EV_KEY: [e.KEY_F13]}, name='coinlimit test keyboard', vendor=0x1209, product=0xC00F, version=1, bustype=e.BUS_USB)
    open(path, 'a').close()
    print('ready', flush=True)
    with open(path) as commands:
        while True:
            line = commands.readline()
            if not line:
                time.sleep(0.002)
                continue
            if not line.endswith('\n'):  # half-written line: read it again
                commands.seek(commands.tell() - len(line.encode()), os.SEEK_SET)
                time.sleep(0.002)
                continue
            pad, button, value = line.split()
            ui = keyboard if button == 'KEY' else pads[int(pad) - 1]
            ui.write(e.EV_KEY, e.KEY_F13 if button == 'KEY' else BUTTONS[button], int(value))
            ui.syn()
            print(f'{time.monotonic():.3f} {line.strip()}', flush=True)


if __name__ == '__main__':
    main()
