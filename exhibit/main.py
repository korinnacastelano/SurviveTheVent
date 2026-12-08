# Survive the Vent - Pico W controller, BENCH BUILD (belt calibration)
#
# Same game commands and replies as the main controller (CAVE_ENTER ... RESET_ALL, each answered with
# "DONE:<command>"), so the game's MATLAB code works with it unchanged. On top of that it takes the
# bench commands that m5/firmware/bench/belt_bench.m sends:
#
#   POS                    print "POS <snail mm> <mining mm>"
#   GET                    print the settings ("CFG ...") and the stops ("STOPS SNAIL ...", "STOPS MINE ...")
#   JOG SNAIL|MINE <mm>    move that belt by <mm> (minus = back toward the start)
#   GOTO SNAIL|MINE <mm>   move that belt to <mm> from its zero
#   ZERO SNAIL|MINE|ALL    where the carriage is now becomes 0
#   SET <name> <value>     change a setting right away (names in CFG below); SET CLAW_REST or
#                          CLAW_STRIKE also moves the claw to that angle so you can see it (a belt
#                          move raises the claw back to CLAW_REST first)
#   STOP <name> <mm>       move a stop: CAVE HEART CRAB APPROACH VENT (snail) or OUT (mining)
#   SAVE                   keep the settings and stops on the Pico (calib.json, read at every power up)
#   FORGET                 delete calib.json (the defaults below come back at the next power up)
#   DRILL <seconds>        spin the drill motor at DRILL_PCT for that long (up to 30 s), then stop
#   VENTTEST <percent>     light the whole vent strip at once at that brightness (5 if left out, 0 = off)
#
# The snail's last two game moves: MOVE_HOME_STOP takes it to the APPROACH stop (just outside the vent, where
# the "pick a home" question is asked), and VENT_LEDS_ON takes it into the vent (the VENT stop) and then
# lights the vent. The game sends the same two commands as before.
#
# The arcade buttons report themselves: "BTN CAVE|HEART|CRAB 1" when pressed, "... 0" when let go. Between
# games a press also lights its part (see ARCADE BUTTONS below).
#
# The tablet's web game also sends:
#   HELLO <date> <time>    the tablet's clock when the game page connects (start of this run)
#   LOG <age level> <seconds> <start date> <start time> <end date> <end time>
#                          one finished play; the play log is at http://192.168.4.1/log
#                          (/log.txt downloads it, /plays.csv has every run's plays)
#
# SOUND CUES: while an action runs, the Pico prints a short line at the exact moment something
# happens, and the game (MATLAB or the tablet page) plays the matching sound:
#   LUB / DUB              first and second flash of each heartbeat
#   HIT                    the claw lands on the shell
#   VENT                   the vent lights start
#
# Commands come over USB (belt_bench, or the game on a computer) or WiFi (the game on the tablet): the Pico
# runs its own network SurviveTheVent and listens at 192.168.4.1 port 7777 (link.py; replies go to both).
# While a belt moves, the Pico prints "POS ..." about 10 times a second, and any character it receives
# stops the move (MATLAB sends "!"); the same goes for a drill spin. BOOTSEL still stops a move too. Every move prints "TGT <belt> <mm>"
# when it starts and "MOVE <seconds> s" plus one more POS line when it ends.
#
# Positions are counted steps, not measured: the Pico knows where it sent a carriage, not where it is.
# If a carriage skips steps, the count is off by that much until it is zeroed again.
#
# The lights, claw and game command code is Korinna's controller as of 11/23. Changed: the claw's two
# angles are settings (CLAW_REST, CLAW_STRIKE in CFG) so the sweep can be tuned on the crab. The belt
# code is Josh's belt.py with per-belt current and steps per mm so each can be tuned on its own.


import json                    # calib.json (saved settings and stops)
import os                      # deleting calib.json
import sys
import time                    # timing for movements and lights

import neopixel                # driver for the addressable LED strips
import rp2                     # BOOTSEL button (stops a belt move)
from machine import PWM, Pin   # GPIO pins, servo and motor PWM

import link                    # USB plus WiFi (link.py, next to main.py on the Pico)
link.start()                   # starts the Pico's own network SurviveTheVent for the tablet; never blocks
print = link.say               # every print also goes out over WiFi


# =====================================================================
# SETTINGS: LIGHTS AND CLAW (Korinna's)
# =====================================================================
# Pins (GP2-GP9 and GP19-GP21 are used by the belt drivers)
STRIP_PIN = 0          # data line of the bacteria/cave LED strip
SERVO_PIN = 15         # crab claw servo
HEART_PIN = 16         # heart LED
VENT_PIN  = 10         # data line of the vent LED strip (GP9 is taken by the mining belt driver)

# Bacteria / cave LED strip
NUM_LEDS     = 8               # how many LEDs are on the strip
CAVE_DIM     = (0, 3, 0)      # faint green when the snail enters the cave
BACTERIA_ON  = (0, 120, 0)     # bright green for the bacteria
STEP_MS      = 60              # time between each LED lighting up (cascade speed)

# Home vent LED strip
VENT_LEDS       = 109              # how many LEDs are on the vent strip
VENT_ON         = (255, 215, 0)    # gold for the home vent
VENT_BRIGHTNESS = 1.0              # 0.0 to 1.0; lower this if the power supply can't keep up
VENT_STEP_MS    = 20               # time between each vent LED lighting up (109 LEDs = about 2 s)

# Heartbeat
HEART_BEAT_TIME = 0.5          # seconds for each part of one beat
HEART_BEATS     = 3            # how many beats to play

# Crab claw servo
# On the crab, a lower angle swings the arm down and 60 is about level. Korinna's 60 rest / 5 strike went
# from level to down; the claw should rest up and strike down to about level. These are the defaults:
# tune them with SET (belt_bench: claw up / claw strike), SAVE keeps them.
CLAW_REST   = 115              # resting angle, claw up (degrees)
CLAW_STRIKE = 60               # strike angle, claw down on the shell (degrees)
CLAW_HITS   = 3                # number of strikes
CLAW_MOVE_S = 0.3              # time to wait for each move
CLAW_HIT_S  = 0.15             # after sending the claw down, when it reaches the shell (the clang
                               # plays then); raise it if the sound comes early, lower it if late


# =====================================================================
# SETTINGS: ARCADE BUTTONS
# =====================================================================
# Each button's switch goes from its pin to GND; the pin's built-in pull-up makes it read 0 while pressed.
# Their LEDs are wired to power and always on, so no code. As wired on the deck (checked 12/03 with
# the dev mode lamps, twice): CAVE on GP17 (Pico pin 22), HEART on GP18 (pin 24), CRAB on GP22 (pin 29).
BUTTONS = (("CAVE", 17), ("HEART", 18), ("CRAB", 22))
DEBOUNCE_MS   = 30             # a press or release counts once the pin has read the same this long
BUTTON_POLL_MS = 10            # how often the buttons are read while waiting for MATLAB
ATTRACT_HOLD_S = 3             # CAVE: how long the bacteria stay lit after the cascade
ATTRACT_BEATS  = 2             # HEART: heartbeats per press


# =====================================================================
# SETTINGS: DRILL MOTOR
# =====================================================================
# A 130 size DC motor can't run from a GPIO pin (a pin gives about 12 mA; the motor draws about 400 mA
# running and 2.5 A jammed). As built, in place of wiring v4.2's AO3400A MOSFET: GP13 -> 1k -> base of an
# S8050 NPN transistor (TO-92, flat face toward you: emitter, base, collector, so the base is the middle
# leg), emitter to GND, collector to the motor's - lead, motor + lead to 5 V. A flyback diode across the
# motor, stripe to 5 V, takes the kick when the transistor turns off. GP13 high = drill on, same as the
# MOSFET. No pull-down is needed: the RP2040's built-in pull-down holds GP13 low until this program
# starts, so the drill stays off at boot.
# The 1k lets about 2.5 mA into the base ((3.3 V - 0.8 V) / 1k), and the S8050 passes roughly 100 times
# that, so it tops out near 0.3 A whatever the motor asks for. A jam can no longer pull 2.5 A from the
# supply, but the transistor then holds most of the 5 V at 0.3 A (about 1.3 W fully on) and a TO-92 S8050
# is rated about 0.6 W, so the duty cap now protects the transistor: a jam at 50 % is about 0.65 W.
# These are estimates. Spin in short bursts and feel the S8050 after a jam. If the drill runs weak, a
# 470 ohm base resistor roughly doubles the base current.
DRILL_PIN = 13         # PWM slice 6B; nothing else uses slice 6 (GP12 is free)
DRILL_HZ  = 1000       # PWM frequency (slow enough for the S8050 to switch cleanly)
DRILL_MAX = 50         # duty cap in % (S8050 heat if the drill jams, see above)


# =====================================================================
# SETTINGS: BELT DRIVES
# =====================================================================
# Two NEMA 17 steppers, each on a SparkFun TB6612FNG board, full steps with both coils on. The TB6612 has
# no current limit of its own, so a 20 kHz PWM on PWMA/PWMB sets the coil current:
# duty = amps x (coil ohms + driver ohms) / VM. Coils are switched off after every move.

# pins (same as m4/picow/config.py and jog.py)
STBY_GP = 19                                   # standby on both drivers
SNAIL_PINS = (2, 3, 4, 5)                      # AIN1, AIN2, BIN1, BIN2 on the snail driver
SNAIL_PWM_GP = 20                              # PWMA and PWMB tied together
MINE_PINS = (6, 7, 8, 9)
MINE_PWM_GP = 21

# motors
VM_VOLTS = 5.0                                 # motor supply on VM
DRIVER_OHMS = 1.0                              # TB6612 switch resistance, roughly (from jog.py)
SNAIL_OHMS = 2.0                               # larger motor, on the snail belt (config.py, jog.py)
MINE_OHMS = 4.0                                # skinnier motor (17HE08-1004S), on the mining belt
PWM_HZ = 20000

# Settings MATLAB can change with SET, and SAVE keeps. Speeds are mm/s, ACCEL is mm/s per second, AMPS is
# the coil current target, SPM is steps per mm (200 full steps per turn on a 20 tooth GT2 pulley,
# 40 mm per turn, is 5).
CFG = {
    "SPEED": 15.0,             # cruise for stage moves and jogs (jog.py default that carried the snail)
    "RETURN_SPEED": 20.0,      # cruise for RESET_ALL (500 mm back in under 30 s)
    "CREEP": 3.0,              # speed at the start and end of every move
    "ACCEL": 60.0,             # speeding up and slowing down
    "SNAIL_AMPS": 0.7,
    "MINE_AMPS": 0.7,
    "SNAIL_SPM": 5.0,
    "MINE_SPM": 5.0,
    "SNAIL_INVERT": 0,         # 1 flips the direction
    "MINE_INVERT": 0,
    "RESET_TOGETHER": 1,       # 1 = both belts reset at once (about 1.4 A), 0 = one after the other
    "CLAW_REST": CLAW_REST,    # degrees, 0 to 180
    "CLAW_STRIKE": CLAW_STRIKE,
    "DRILL_PCT": DRILL_MAX,    # drill motor power in %, at most DRILL_MAX
    "VENT_PCT": 30,            # vent strip brightness in %. 109 LEDs at 100 % gold draw about 4 A, more
                               # than a USB supply gives: the voltage sags and the strip stops part way up
}
AMPS_MAX = 1.0                 # SET refuses more: the TB6612 overheats above about 1 A with both coils on

# positions (mm from zero). Spawn and parked are always 0: move them with ZERO, not STOP.
SNAIL_ORDER = ("spawn", "cave", "heart", "crab", "approach", "vent")
SNAIL_STOPS = {"spawn": 0, "cave": 110, "heart": 250, "crab": 370, "approach": 440, "vent": 500}
MINE_STOPS = {"parked": 0, "out": 285}         # parked x -238 to stopped x 47 in the laser layout
CALIB_FILE = "calib.json"

FULL = ((1, 0, 1, 0), (0, 1, 1, 0), (0, 1, 0, 1), (1, 0, 0, 1))   # coil states, pin order AIN1 AIN2 BIN1 BIN2


# =====================================================================
# HARDWARE
# =====================================================================
strip = neopixel.NeoPixel(Pin(STRIP_PIN), NUM_LEDS)
try:
    heart = Pin(HEART_PIN, Pin.OUT, drive=Pin.DRIVE_3)   # 12 mA pin drive instead of the default 4 mA
except (AttributeError, TypeError, ValueError):
    heart = Pin(HEART_PIN, Pin.OUT)                      # older MicroPython without drive strength
vent  = neopixel.NeoPixel(Pin(VENT_PIN), VENT_LEDS)

# The servo is controlled by a pulse sent 50 times a second (every 20 ms).
servo = PWM(Pin(SERVO_PIN))
servo.freq(50)
claw_angle = None                              # last angle sent to the servo

drill = PWM(Pin(DRILL_PIN))
drill.freq(DRILL_HZ)
drill.duty_u16(0)

stby = Pin(STBY_GP, Pin.OUT, value=0)
stopped = False                                # True after a move was stopped



class Belt:
    def __init__(self, name, key, pins, pwm_gp, ohms):
        self.name, self.key, self.ohms = name, key, ohms   # key is the CFG prefix: SNAIL or MINE
        self.ins = [Pin(g, Pin.OUT, value=0) for g in pins]
        self.pwm = PWM(Pin(pwm_gp))
        self.pwm.freq(PWM_HZ)
        self.pwm.duty_u16(0)
        self.phase = 0
        self.steps = 0                         # position in steps from zero
        self.invert = False

    def spm(self):
        return CFG[self.key + "_SPM"]

    def mm(self):
        return self.steps / self.spm()

    def _apply(self):
        s = FULL[self.phase]
        for p, v in zip(self.ins, s):
            p.value(v)

    def energize(self):
        amps = CFG[self.key + "_AMPS"]
        self.invert = bool(CFG[self.key + "_INVERT"])
        self.pwm.duty_u16(int(min(1.0, amps * (self.ohms + DRIVER_OHMS) / VM_VOLTS) * 65535))
        self._apply()                          # hold the current phase so the first step is clean

    def step(self, d):
        self.phase = (self.phase + (-d if self.invert else d)) % 4
        self.steps += d
        self._apply()

    def release(self):
        for p in self.ins:
            p.value(0)                         # coils off (never both inputs high: that is a short brake)
        self.pwm.duty_u16(0)


snail = Belt("snail", "SNAIL", SNAIL_PINS, SNAIL_PWM_GP, SNAIL_OHMS)
mine = Belt("mining", "MINE", MINE_PINS, MINE_PWM_GP, MINE_OHMS)
BELTS = {"SNAIL": snail, "MINE": mine, "MINING": mine}


# =====================================================================
# BELT MOVES
# =====================================================================
def print_pos():
    print("POS %.2f %.2f" % (snail.mm(), mine.mm()))


def _run(moves, speed):
    """moves: list of (belt, target_steps). Steps every belt toward its target on its own speed ramp, all in
    one loop. Prints POS about 10 times a second. BOOTSEL or any character on the serial line stops it."""
    global stopped
    creep, accel = CFG["CREEP"], CFG["ACCEL"]
    jobs = []
    for b, target in moves:
        n = target - b.steps
        if n:
            # belt, direction, steps left, speed, next tick, steps per mm
            jobs.append([b, 1 if n > 0 else -1, abs(n), creep, 0, b.spm()])
            print("TGT %s %.2f" % (b.key, target / b.spm()))
    if not jobs:
        return True
    link.drain()                               # drop a stale stop character from before this move
    claw_clear()                               # never drive a belt with the claw down
    stby.value(1)
    started = time.ticks_ms()
    now = time.ticks_us()
    for j in jobs:
        j[0].energize()
        j[4] = time.ticks_add(now, int(1000000 / (creep * j[5])))
    last_pos = time.ticks_ms()
    ok = True
    try:
        while jobs:
            if rp2.bootsel_button():
                stopped, ok = True, False
                print("belt: stopped by BOOTSEL")
                break
            if link.pending():                 # any character from MATLAB (USB or WiFi) stops the move
                link.drain()
                stopped, ok = True, False
                print("belt: stopped from MATLAB")
                break
            now = time.ticks_us()
            for j in jobs:
                b, d, left, v, due, spm = j
                if time.ticks_diff(now, due) < 0:
                    continue
                b.step(d)
                left -= 1
                dt = 1.0 / (v * spm)
                brake_mm = (v * v - creep * creep) / (2 * accel)
                if left / spm <= brake_mm:
                    v = max(creep, v - accel * dt)
                else:
                    v = min(speed, v + accel * dt)
                due = time.ticks_add(due, int(1000000 / (v * spm)))
                if time.ticks_diff(time.ticks_us(), due) > 20000:
                    due = time.ticks_us()      # fell far behind (printing): resync instead of bursting steps
                j[2], j[3], j[4] = left, v, due
            for j in [j for j in jobs if j[2] == 0]:
                j[0].release()
                jobs.remove(j)
            if time.ticks_diff(time.ticks_ms(), last_pos) >= 100:
                last_pos = time.ticks_ms()
                print_pos()
    finally:
        for j in jobs:
            j[0].release()
        snail.release()
        mine.release()
        stby.value(0)
    print("MOVE %.2f s" % (time.ticks_diff(time.ticks_ms(), started) / 1000))
    print_pos()
    return ok


def belt_set_zero():
    """call with the snail at spawn and the drill parked in its cave (nothing reads a home switch yet)"""
    snail.steps = 0
    mine.steps = 0


def goto_mm(b, mm, speed=None):
    return _run([(b, int(round(mm * b.spm())))], speed or CFG["SPEED"])


def belt_snail_to(stop):
    return goto_mm(snail, SNAIL_STOPS[stop] if isinstance(stop, str) else float(stop))


def belt_mine_out():
    return goto_mm(mine, MINE_STOPS["out"])


def belt_mine_in():
    return goto_mm(mine, 0)


def belt_reset():
    speed = CFG["RETURN_SPEED"]
    if CFG["RESET_TOGETHER"]:
        return _run([(snail, 0), (mine, 0)], speed)
    a = _run([(snail, 0)], speed)
    return _run([(mine, 0)], speed) and a


def belt_where():
    return "snail %.1f mm, mining %.1f mm" % (snail.mm(), mine.mm())


def check_belt(ok):
    """A belt move returns False if it was stopped; report that to MATLAB."""
    if not ok:
        print("ERR:belt move stopped, at " + belt_where())


# =====================================================================
# LIGHT AND CLAW HELPERS (Korinna's)
# =====================================================================
def set_angle(angle):
    """Move the servo to an angle between 0 and 180 degrees."""
    global claw_angle
    angle = max(0, min(180, angle))            # keep it in the safe range
    claw_angle = angle                         # bench: remembered so a belt never moves with the claw down
    pulse_us = 500 + (angle / 180) * 2000      # 0 deg = 500 us, 180 deg = 2500 us
    # One cycle at 50 Hz is 20000 us, so duty = pulse / 20000 of the full 65535
    servo.duty_u16(int(pulse_us / 20000 * 65535))


def claw_clear():
    """Raise the claw to rest if it isn't there (SET CLAW_STRIKE leaves it down), before a belt moves."""
    if claw_angle != CFG["CLAW_REST"]:
        set_angle(CFG["CLAW_REST"])
        time.sleep(CLAW_MOVE_S)


def scaled(color, brightness):
    """Dim a (red, green, blue) color by a brightness from 0.0 to 1.0."""
    return tuple(int(c * brightness) for c in color)


def fill_strip(color):
    """Set every LED on the strip to the same color at once."""
    strip.fill(color)
    strip.write()


def fill_vent(color):
    """Set every LED on the vent strip to the same color at once."""
    vent.fill(color)
    vent.write()


def cascade_strip(color):
    """Light the strip one LED at a time, from the entrance to the far end. Stay lit."""
    for i in range(NUM_LEDS):
        strip[i] = color
        strip.write()
        time.sleep_ms(STEP_MS)


def cascade_vent(color):
    """Light the vent strip one LED at a time, from the bottom to the top. Stay lit."""
    for i in range(VENT_LEDS):
        vent[i] = color
        vent.write()
        time.sleep_ms(VENT_STEP_MS)


def heartbeat(led, t):
    """Two quick flashes, then a longer pause. Stays lit up through gameplay.
    Prints LUB and DUB as each flash starts so MATLAB plays the heartbeat sound with it."""
    led.on()
    print("LUB")
    time.sleep(t)
    led.off()
    time.sleep(t)
    led.on()
    print("DUB")
    time.sleep(t)
    led.off()
    time.sleep(2 * t)
    led.on()


# =====================================================================
# DRILL MOTOR
# =====================================================================
def drill_set(pct):
    """Drill motor power in percent (0 = off), capped at DRILL_MAX."""
    pct = max(0, min(DRILL_MAX, pct))
    drill.duty_u16(int(pct * 65535 / 100))


def drill_spin(seconds, pct=None):
    """Spin the drill for some seconds, then stop. A character from MATLAB (the stop button) or BOOTSEL
    stops it early. Returns False if it was stopped."""
    link.drain()                           # drop a stale stop character
    ok = True
    end = time.ticks_add(time.ticks_ms(), int(seconds * 1000))
    drill_set(CFG["DRILL_PCT"] if pct is None else pct)
    try:
        while time.ticks_diff(end, time.ticks_ms()) > 0:
            if rp2.bootsel_button() or link.pending():
                link.drain()
                print("drill: stopped")
                ok = False
                break
            time.sleep_ms(10)
    finally:
        drill_set(0)                       # always off afterward, even after an error
    return ok


# =====================================================================
# ACTIONS (one per MATLAB command, Korinna's)
# =====================================================================
def cave_enter():
    check_belt(belt_snail_to("cave"))
    fill_strip(CAVE_DIM)           # faint light so the cave isn't pitch black


def cave_leds_change():
    cascade_strip(BACTERIA_ON)     # bacteria light up green, one by one


def move_heart_stop():
    check_belt(belt_snail_to("heart"))


def heart_leds_beat():
    for _ in range(HEART_BEATS):
        heartbeat(heart, HEART_BEAT_TIME)


def move_crab_stop():
    check_belt(belt_snail_to("crab"))


def claw_strike_3():
    set_angle(CFG["CLAW_REST"])
    time.sleep(CLAW_MOVE_S)
    for _ in range(CLAW_HITS):
        set_angle(CFG["CLAW_STRIKE"])
        time.sleep(CLAW_HIT_S)                      # claw travelling down
        print("HIT")                                # claw on the shell: MATLAB plays the clang
        time.sleep(max(0, CLAW_MOVE_S - CLAW_HIT_S))
        set_angle(CFG["CLAW_REST"])
        time.sleep(CLAW_MOVE_S)


def move_home_stop():
    # After the crab the snail stops at APPROACH, just outside the vent, and waits there for the
    # "pick a home" question. It goes into the vent when that question is answered (vent_leds_on).
    check_belt(belt_snail_to("approach"))


def vent_leds_on():
    check_belt(belt_snail_to("vent"))                # the snail goes home, into the vent (no move if already there)
    print("VENT")                                    # MATLAB starts the vent sound with the lights
    cascade_vent(scaled(VENT_ON, VENT_BRIGHTNESS * CFG["VENT_PCT"] / 100))   # gold, from the bottom up


def mining_start():
    check_belt(belt_mine_out())


def reset_all():
    drill_set(0)                   # drill off (bench addition; the reset budget assumes it)
    fill_strip((0, 0, 0))          # all strip LEDs off
    heart.off()
    fill_vent((0, 0, 0))           # vent strip off
    set_angle(CFG["CLAW_REST"])    # claw back to resting position
    check_belt(belt_reset())       # snail and drill back to the start


COMMANDS = {
    "CAVE_ENTER":       cave_enter,
    "CAVE_LEDS_CHANGE": cave_leds_change,
    "MOVE_HEART_STOP":  move_heart_stop,
    "HEART_LEDS_BEAT":  heart_leds_beat,
    "MOVE_CRAB_STOP":   move_crab_stop,
    "CLAW_STRIKE_3":    claw_strike_3,
    "MOVE_HOME_STOP":   move_home_stop,
    "VENT_LEDS_ON":     vent_leds_on,
    "MINING_START":     mining_start,
    "RESET_ALL":        reset_all,
}


# =====================================================================
# ARCADE BUTTONS
# =====================================================================
# Every press and release is reported as "BTN <name> 1" or "BTN <name> 0" (belt_bench lights a lamp; the
# game program prints and ignores it). Between games (at power up and after RESET_ALL, until the next
# game command) a press also lights its part of the exhibit for a few seconds. During a game it doesn't,
# so the lights the game set stay as they are. Buttons are only read while nothing else runs, so a press
# never interrupts a belt move. The light shows never block: see the shows below.
class Button:
    def __init__(self, name, gp):
        self.name = name
        self.pin = Pin(gp, Pin.IN, Pin.PULL_UP)
        self.down = False                  # pressed, after debouncing
        self.raw = False                   # the last reading
        self.t = time.ticks_ms()           # when the reading last changed

    def changed(self):
        """True once each time the button goes down or comes back up (after DEBOUNCE_MS of no bounce)."""
        raw = self.pin.value() == 0
        now = time.ticks_ms()
        if raw != self.raw:
            self.raw, self.t = raw, now
        elif raw != self.down and time.ticks_diff(now, self.t) >= DEBOUNCE_MS:
            self.down = raw
            return True
        return False


# Each button's light show is written as a list of steps that the main loop works through a little at a
# time (a generator: every "yield" says how many ms to wait before its next step). Nothing waits inside a
# show, so the buttons are still read while shows play (a release is reported at once) and several shows
# can play at the same time. Shows make no sound cues: those are for the game.
def show_cave():
    for i in range(NUM_LEDS):              # the same green cascade as CAVE_LEDS_CHANGE
        strip[i] = BACTERIA_ON
        strip.write()
        yield STEP_MS
    yield int(ATTRACT_HOLD_S * 1000)
    fill_strip((0, 0, 0))


def show_heart():
    t = int(HEART_BEAT_TIME * 1000)
    for _ in range(ATTRACT_BEATS):
        heart.on()
        yield t
        heart.off()
        yield t
        heart.on()
        yield t
        heart.off()
        yield 2 * t


def show_crab():
    set_angle(CFG["CLAW_STRIKE"])          # one swipe of the claw
    yield int(CLAW_MOVE_S * 1000)
    set_angle(CFG["CLAW_REST"])
    yield int(CLAW_MOVE_S * 1000)


SHOWS = {"CAVE": show_cave, "HEART": show_heart, "CRAB": show_crab}
running = {}                               # shows playing now: name -> [generator, when its next step is due]
buttons = [Button(name, gp) for name, gp in BUTTONS]
playing = False                            # True from the first game command until RESET_ALL


def start_show(name):
    if name not in running:                # pressing again while its show plays changes nothing
        running[name] = [SHOWS[name](), time.ticks_ms()]


def run_shows():
    """Do the next step of every show that is due."""
    now = time.ticks_ms()
    for name in list(running):
        gen, due = running[name]
        if time.ticks_diff(now, due) < 0:
            continue
        try:
            running[name][1] = time.ticks_add(now, next(gen))
        except StopIteration:
            del running[name]
        except Exception as e:
            del running[name]
            print("BTN %s lights failed: %s" % (name, e))


def stop_shows():
    """A command is about to run: end the shows and put their lights and the claw back."""
    if not running:
        return
    if "CAVE" in running:
        fill_strip((0, 0, 0))
    if "HEART" in running:
        heart.off()
    if "CRAB" in running:
        set_angle(CFG["CLAW_REST"])
    running.clear()


def check_buttons():
    for b in buttons:
        if not b.changed():
            continue
        if not b.down:
            print("BTN %s 0" % b.name)
        elif playing:
            print("BTN %s 1 (game on: no lights until RESET_ALL)" % b.name)
        else:
            print("BTN %s 1" % b.name)
            start_show(b.name)
    run_shows()


# =====================================================================
# PLAY LOG (sent by the tablet's web game)
# =====================================================================
AGE_LABELS = ("6 to 7", "8 to 9", "10+")
PLAYS_FILE = "plays.csv"           # every finished play of every run: run, age level, start, end, seconds
RUN_FILE = "run.txt"               # run counter, one more at every power up
run_started = None                 # the tablet's clock at the first HELLO since power up
plays = []                         # (age level, start, end, seconds) since power up


def _next_run():
    try:
        with open(RUN_FILE) as f:
            n = int(f.read().strip()) + 1
    except (OSError, ValueError):
        n = 1
    try:
        with open(RUN_FILE, "w") as f:
            f.write(str(n))
    except OSError:
        pass
    return n


run_no = _next_run()


def fmt_duration(secs):
    secs = int(round(secs))
    return "%d min %02d s" % (secs // 60, secs % 60)


def log_hello(args):
    global run_started
    if run_started is None and args:
        run_started = " ".join(args)


def log_play(args):
    """LOG <level> <seconds> <start date> <start time> <end date> <end time>"""
    level, secs = int(args[0]), int(float(args[1]))
    start, end = args[2] + " " + args[3], args[4] + " " + args[5]
    plays.append((level, start, end, secs))
    try:
        with open(PLAYS_FILE, "a") as f:       # kept on the Pico, so it survives a power cut
            f.write("%d,%d,%s,%s,%d\n" % (run_no, level, start, end, secs))
    except OSError as e:
        print("ERR:could not save the play (%s)" % e)
    print("PLAY %d saved, %s" % (len(plays), fmt_duration(secs)))


def play_log_text():
    out = []
    add = out.append
    add("SURVIVE THE VENT - PLAY LOG")
    add("Run %d started:  %s" % (run_no, run_started or "(no game page has connected yet)"))
    add("Last play ended: %s" % (plays[-1][2] if plays else "-"))
    add("")
    add("A play starts when the age group is picked and ends when Continue is")
    add("pressed after the mining screen. Games left unfinished are not counted.")
    add("")
    add("%-6s %-10s %-21s %-21s %s" % ("Play", "Age", "Started", "Finished", "Time played"))
    add("-" * 76)
    for i, (lv, st, en, sec) in enumerate(plays):
        age = AGE_LABELS[lv - 1] if 1 <= lv <= len(AGE_LABELS) else "?"
        add("%-6d %-10s %-21s %-21s %s" % (i + 1, age, st, en, fmt_duration(sec)))
    if not plays:
        add("(no finished plays yet)")
    add("-" * 76)
    add("")
    secs = [p[3] for p in plays]
    add("Number of plays:       %d" % len(plays))
    add("Total time played:     %s" % fmt_duration(sum(secs)))
    if plays:
        add("Average time engaged:  %s" % fmt_duration(sum(secs) / len(secs)))
        add("Shortest / longest:    %s / %s" % (fmt_duration(min(secs)), fmt_duration(max(secs))))
    else:
        add("Average time engaged:  -")
    for lv in range(1, len(AGE_LABELS) + 1):
        add("Plays, ages %-9s  %d" % (AGE_LABELS[lv - 1] + ":", sum(1 for p in plays if p[0] == lv)))
    add("")
    add("Plays from every run (spreadsheet): /plays.csv")
    return "\n".join(out) + "\n"


def plays_csv():
    try:
        with open(PLAYS_FILE) as f:
            text = f.read()
    except OSError:
        text = ""
    return "run,age_level,started,finished,seconds\n" + text


link.route("/log", lambda: ("text/plain; charset=utf-8", play_log_text(), None))
link.route("/log.txt", lambda: ("text/plain; charset=utf-8", play_log_text(), "play_log_run%d.txt" % run_no))
link.route("/plays.csv", lambda: ("text/csv; charset=utf-8", plays_csv(), "plays_all_runs.csv"))


# =====================================================================
# BENCH COMMANDS (calibration from MATLAB)
# =====================================================================
def print_cfg():
    try:
        import gc
        gc.collect()
        print("MEM free %d bytes" % gc.mem_free())   # how much working memory the Pico has left
    except Exception:
        pass
    print("CFG " + " ".join("%s=%g" % (k, CFG[k]) for k in sorted(CFG)))
    print("STOPS SNAIL " + " ".join("%s=%g" % (k, SNAIL_STOPS[k]) for k in SNAIL_ORDER))
    print("STOPS MINE parked=%g out=%g" % (MINE_STOPS["parked"], MINE_STOPS["out"]))


def set_cfg(key, value):
    if key not in CFG:
        raise ValueError("unknown setting " + key)
    if key.endswith("_INVERT") or key == "RESET_TOGETHER":
        value = 1 if value else 0
    elif key.startswith("CLAW_"):
        if not 0 <= value <= 180:
            raise ValueError(key + " must be 0 to 180 degrees")
    elif key == "VENT_PCT" and not 0 < value <= 100:
        raise ValueError("VENT_PCT must be above 0 and at most 100 %")
    elif key == "DRILL_PCT" and not 0 < value <= DRILL_MAX:
        raise ValueError("DRILL_PCT must be above 0 and at most %g %%" % DRILL_MAX)
    elif key.endswith("_AMPS") and not 0 < value <= AMPS_MAX:
        raise ValueError("%s must be above 0 and at most %g A" % (key, AMPS_MAX))
    elif value <= 0:
        raise ValueError(key + " must be above 0")
    CFG[key] = value
    if key.startswith("CLAW_"):
        set_angle(value)               # show the new angle on the crab right away


def set_stop(name, mm):
    if name == "out":
        MINE_STOPS["out"] = mm
    elif name in SNAIL_STOPS and name != "spawn":
        SNAIL_STOPS[name] = mm
    else:
        raise ValueError("can't set stop " + name + " (spawn and parked are 0: use ZERO there instead)")


def save_calib():
    with open(CALIB_FILE, "w") as f:
        json.dump({"cfg": CFG, "snail_stops": SNAIL_STOPS, "mine_out": MINE_STOPS["out"]}, f)


def load_calib():
    """Reads calib.json if SAVE wrote one. Returns True if it did."""
    try:
        with open(CALIB_FILE) as f:
            d = json.load(f)
    except (OSError, ValueError):
        return False
    for k, v in d.get("cfg", {}).items():
        if k in CFG:
            CFG[k] = v
    for k, v in d.get("snail_stops", {}).items():
        if k in SNAIL_STOPS and k != "spawn":
            SNAIL_STOPS[k] = v
    if "mine_out" in d:
        MINE_STOPS["out"] = d["mine_out"]
    CFG["DRILL_PCT"] = min(CFG["DRILL_PCT"], DRILL_MAX)   # a save from the MOSFET build may say 60
    return True


def bench(cmd):
    """Runs a bench command. Returns False if cmd is not one."""
    parts = cmd.split()
    op, args = parts[0], parts[1:]
    if op == "POS":
        print_pos()
    elif op == "GET":
        print_cfg()
    elif op in ("JOG", "GOTO"):
        b = BELTS[args[0]]
        mm = float(args[1])
        target = b.steps + int(round(mm * b.spm())) if op == "JOG" else int(round(mm * b.spm()))
        check_belt(_run([(b, target)], CFG["SPEED"]))
    elif op == "ZERO":
        for b in ((snail, mine) if args[0] == "ALL" else (BELTS[args[0]],)):
            b.steps = 0
        print_pos()
    elif op == "SET":
        set_cfg(args[0], float(args[1]))
        print_cfg()
    elif op == "STOP":
        set_stop(args[0].lower(), float(args[1]))
        print_cfg()
    elif op == "SAVE":
        save_calib()
        print("SAVED " + CALIB_FILE)
    elif op == "DRILL":
        seconds = float(args[0]) if args else 3.0
        if not 0 <= seconds <= 30:
            raise ValueError("seconds must be 0 to 30")
        drill_spin(seconds)
    elif op == "VENTTEST":
        # the whole vent strip at once, dim (default 5 %, about 0.2 A): if every LED lights, the strip and its
        # data line are fine and a strip that stops part way in the game is short of power; if it still
        # stops at the same LED, that LED or the joint before it is broken. VENTTEST 0 turns it off.
        pct = float(args[0]) if args else 5.0
        if not 0 <= pct <= 100:
            raise ValueError("percent must be 0 to 100")
        fill_vent(scaled(VENT_ON, pct / 100))
    elif op == "HELLO":
        log_hello(args)
    elif op == "LOG":
        log_play(args)
    elif op == "FORGET":
        try:
            os.remove(CALIB_FILE)
            print("FORGOT " + CALIB_FILE + " (defaults come back at the next power up)")
        except OSError:
            print("no " + CALIB_FILE + " to delete")
    else:
        return False
    return True


# =====================================================================
# START-UP
# =====================================================================
loaded = load_calib()
fill_strip((0, 0, 0))
heart.off()
fill_vent((0, 0, 0))
set_angle(CFG["CLAW_REST"])
belt_set_zero()                    # wherever the carriages are now counts as the start
print("READY" + (" calib.json" if loaded else ""))   # MATLAB ignores this; handy when testing in Thonny


# =====================================================================
# MAIN LOOP
# =====================================================================
import gc                      # tidying memory while idle, so a long day doesn't run it out
import machine                 # restart after repeated errors

ERRORS_FILE = "errors.txt"     # anything that went wrong outside a command, newest last (http://192.168.4.1/errors)
last_gc = time.ticks_ms()
fails = 0                      # errors in a row


def note_error(e):
    """Keep the program running: write the error down (with where it happened) and carry on."""
    try:
        size = 0
        try:
            size = os.stat(ERRORS_FILE)[6]
        except OSError:
            pass
        with open(ERRORS_FILE, "w" if size > 20000 else "a") as f:
            f.write("run %d, %d s after power up, %d bytes free:\n" % (run_no, time.ticks_ms() // 1000, gc.mem_free()))
            sys.print_exception(e, f)
            f.write("\n")
    except Exception:
        pass
    try:
        print("ERR:program error, carrying on (%s: %s)" % (type(e).__name__, e))
    except Exception:
        pass


def errors_text():
    try:
        with open(ERRORS_FILE) as f:
            return f.read()
    except OSError:
        return "no errors recorded\n"


link.route("/errors", lambda: ("text/plain; charset=utf-8", errors_text(), None))


def serve_once():
    """Wait up to 10 ms for a command; run it if one came, otherwise read the arcade buttons."""
    global playing, last_gc
    line = link.readline(BUTTON_POLL_MS)   # a line from MATLAB or the tablet (USB or WiFi)
    if line is None:
        check_buttons()            # nothing came: read the arcade buttons
        if time.ticks_diff(time.ticks_ms(), last_gc) > 1000:
            gc.collect()
            last_gc = time.ticks_ms()
        return
    cmd = line.strip().upper()
    if not cmd or cmd == "!":
        return                     # blank, or a stop that came in after the move had already ended

    action = COMMANDS.get(cmd)
    if action is not None or cmd.split()[0] in ("JOG", "GOTO", "DRILL", "SET"):
        stop_shows()               # a command that moves or lights something ends the button shows first
    if action is not None:
        playing = cmd != "RESET_ALL"   # the buttons light their part only between games
    try:
        if action is not None:
            action()
        elif not bench(cmd):
            print("ERR:unknown command " + cmd)
    except Exception as e:         # report problems instead of crashing
        print("ERR:" + cmd + " " + str(e))

    # Always answer, even after an error, so MATLAB never hangs waiting
    print("DONE:" + cmd)
    gc.collect()


while True:
    try:
        serve_once()
        fails = 0
    except KeyboardInterrupt:      # Ctrl-C from the computer: stop, as before
        raise
    except Exception as e:         # anything else: note it and keep serving; the exhibit must not go dead
        fails += 1
        note_error(e)
        gc.collect()
        if fails >= 5:             # the same thing keeps failing: start fresh
            time.sleep(1)
            machine.reset()
