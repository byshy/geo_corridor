#!/usr/bin/env python3
"""Drives example/integration_test/drive.dart along a route, with a detour, on
an Android emulator or an iOS simulator that is already booted:

  python3 -I tool/run_e2e.py android emulator-5554 [open] [killed] [reopened] [swiped] [stopped] [rebooted]
  python3 -I tool/run_e2e.py ios <simulator udid> [open] [killed] [reopened]

`open` keeps the app running and in front. `killed` ends its process right
after it started the route. `reopened` does that too and opens it again, with
the geofences still in place. On Android `swiped` removes it from the recent
apps, `stopped` does what Force stop in the settings does and opens the app
again, and `rebooted` restarts the device. All of the platform run by default,
about 5 minutes each. With `--no-build` the app of the last run is used.

With `--routes` the app follows two routes that share the first 3 km. The drive
takes the second one, leaves it, and ends on the first one.

An emulator does not move, so Google Maps is opened to make Android look at the
location after the app was killed.
"""
import math
import os
import re
import subprocess
import sys
import tempfile
import threading
import time

EXAMPLE = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), 'example')
ADB = os.path.expanduser('~/Library/Android/sdk/platform-tools/adb')
ANDROID_ID = 'com.f2fk.geo_corridor_example'
IOS_ID = 'com.f2fk.geoCorridorExample'
MAPS = 'com.google.android.apps.maps'
SPEED = 40  # m/s
# Meters east and north of the start of the route. 3 km along it, away and back, and to the end.
ROUTES = '--routes' in sys.argv
AWAY = 2500 if ROUTES else 1500
PATH = [(0, 0), (3000, 0), (3000, AWAY), (4000, AWAY), (4000, 0), (6000, 0)]
LENGTH = sum(math.dist(a, b) for a, b in zip(PATH, PATH[1:]))
MAX_FENCES = 8 if ROUTES else 6
DEFINES = ['--dart-define=ROUTES=true'] if ROUTES else []


def run(*args, check=True):
    return subprocess.run(args, capture_output=True, text=True, check=check).stdout


def position(east, north):
    return (37.42 + north / 111195, -122.08 + east / (111195 * math.cos(math.radians(37.42))))


def along(distance):
    for (ax, ay), (bx, by) in zip(PATH, PATH[1:]):
        size = math.hypot(bx - ax, by - ay)
        if distance <= size:
            return position(ax + (bx - ax) * distance / size, ay + (by - ay) * distance / size)
        distance -= size
    return position(*PATH[-1])


class Device:
    """Where the device is: at the start, or `drive()`n along PATH and then at its end."""

    def __init__(self):
        self.started = None
        self.alive = True
        threading.Thread(target=self._pump, daemon=True).start()

    def _pump(self):
        while self.alive:
            done = (time.time() - self.started) * SPEED if self.started else 0
            self.locate(*along(done))
            time.sleep(1)


class Android(Device):
    def __init__(self, serial):
        self.serial = serial
        super().__init__()

    def adb(self, *args, check=True):
        return run(ADB, '-s', self.serial, *args, check=check)

    def build(self):
        subprocess.run(['flutter', 'build', 'apk', '--release', '-t', 'integration_test/drive.dart',
                        *DEFINES],
                       cwd=EXAMPLE, check=True, stdout=subprocess.DEVNULL)

    def locate(self, lat, lng):
        self.adb('emu', 'geo', 'fix', str(lng), str(lat), check=False)

    def install(self):
        self.adb('uninstall', ANDROID_ID, check=False)
        self.adb('install', os.path.join(EXAMPLE, 'build/app/outputs/flutter-apk/app-release.apk'))
        for name in ['ACCESS_FINE_LOCATION', 'ACCESS_COARSE_LOCATION',
                     'ACCESS_BACKGROUND_LOCATION', 'POST_NOTIFICATIONS']:
            self.adb('shell', 'pm', 'grant', ANDROID_ID, f'android.permission.{name}', check=False)
        self.adb('shell', 'settings', 'put', 'secure', 'location_mode', '3')
        self.open(MAPS)
        time.sleep(10)  # Makes the system drop the location of an earlier run.
        self.since = self.adb('shell', "date '+%m-%d %H:%M:%S.000'").strip()

    def open(self, package):
        for name in ['ACCESS_FINE_LOCATION', 'ACCESS_COARSE_LOCATION']:
            self.adb('shell', 'pm', 'grant', package, f'android.permission.{name}', check=False)
        # Without --pct-syskeys, monkey fails on emulators that have no physical keys.
        self.adb('shell', 'monkey', '-p', package, '--pct-syskeys', '0', '-c',
                 'android.intent.category.LAUNCHER', '1', check=False)

    def launch(self):
        self.open(ANDROID_ID)

    def pid(self):
        return self.adb('shell', 'pidof', ANDROID_ID, check=False).strip()

    def end_command(self):
        # Android 8 shows a crash dialog whatever the settings say, which keeps
        # the process. This needs an image without Google Play.
        if int(self.adb('shell', 'getprop', 'ro.build.version.sdk')) < 28:
            return f'su 0 kill -9 $(pidof {ANDROID_ID})'
        return f'am crash {ANDROID_ID}'

    def kill(self):
        # A crash dialog would keep the process.
        old = self.adb('shell', 'settings', 'get', 'global', 'hide_error_dialogs').strip()
        self.adb('shell', 'settings', 'put', 'global', 'hide_error_dialogs', '1')
        before = self.pid()
        self.adb('shell', self.end_command())
        time.sleep(4)
        restore = ['delete', 'global', 'hide_error_dialogs'] if old == 'null' else [
            'put', 'global', 'hide_error_dialogs', old]
        self.adb('shell', 'settings', *restore)
        self.open(MAPS)
        return before != '' and self.pid() != before

    def swipe(self):
        tasks = self.adb('shell', 'am', 'stack', 'list')
        task = re.search(r'taskId=(\d+): ' + re.escape(ANDROID_ID), tasks)
        if not task:
            return False
        stack = task[1]
        if int(self.adb('shell', 'getprop', 'ro.build.version.sdk')) < 30:
            stack = re.findall(r'Stack id=(\d+)', tasks[:task.start()])[-1]
        self.adb('shell', 'am', 'stack', 'remove', stack)
        time.sleep(4)
        gone = ANDROID_ID not in self.adb('shell', 'am', 'stack', 'list')
        self.open(MAPS)
        # Phones end a swiped app as soon as its foreground service stops. The
        # emulator keeps it, so this does what they do.
        service = f'dumpsys activity services {ANDROID_ID} | grep -q isForeground=true'
        subprocess.Popen([ADB, '-s', self.serial, 'shell',
                          'settings put global hide_error_dialogs 1; '
                          f'while {service}; do sleep 0.1; done; {self.end_command()}; '
                          'sleep 5; settings delete global hide_error_dialogs'],
                         stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        return gone

    def stop(self):
        self.adb('shell', 'am', 'force-stop', ANDROID_ID)
        time.sleep(2)
        gone = self.pid() == ''
        self.launch()
        time.sleep(5)
        return gone

    def reboot(self):
        # Android saves with a delay that a new app was opened, and does not tell
        # apps that never were about a boot.
        time.sleep(20)
        self.adb('reboot')
        time.sleep(15)
        for _ in range(90):
            if self.adb('shell', 'getprop', 'sys.boot_completed', check=False).strip() == '1':
                break
            time.sleep(2)
        else:
            return False
        time.sleep(30)  # The boot receivers run after this.
        self.open(MAPS)
        return True

    def log(self):
        # Not with -T: on Android 9 that leaves out most of the lines.
        lines = self.adb('logcat', '-d', '-s', 'flutter:I', check=False).splitlines(True)
        return ''.join(line for line in lines if line[:18] >= self.since)

    def clean(self):
        self.alive = False
        self.adb('uninstall', ANDROID_ID, check=False)
        self.adb('shell', 'am', 'force-stop', MAPS, check=False)


class IOS(Device):
    def __init__(self, udid):
        self.udid = udid
        self.stream = None
        super().__init__()

    def simctl(self, command, *args, check=True):
        return run('xcrun', 'simctl', command, self.udid, *args, check=check)

    def build(self):
        subprocess.run(['flutter', 'build', 'ios', '--simulator', '--debug', '-t',
                        'integration_test/drive.dart', *DEFINES], cwd=EXAMPLE, check=True,
                       stdout=subprocess.DEVNULL)

    def locate(self, lat, lng):
        self.simctl('location', 'set', f'{lat},{lng}', check=False)

    def install(self):
        self.simctl('uninstall', IOS_ID, check=False)
        self.simctl('install', os.path.join(EXAMPLE, 'build/ios/iphonesimulator/Runner.app'))
        self.simctl('privacy', 'grant', 'location-always', IOS_ID)
        self.path = os.path.join(tempfile.mkdtemp(), 'log')
        self._stop_log()
        self.stream = subprocess.Popen(
            ['xcrun', 'simctl', 'spawn', self.udid, 'log', 'stream', '--style', 'compact',
             '--predicate', 'eventMessage CONTAINS "CORRIDOR_"'],
            stdout=open(self.path, 'w'), stderr=subprocess.STDOUT)
        time.sleep(2)

    def launch(self):
        self.simctl('launch', IOS_ID)

    def kill(self):
        self.simctl('terminate', IOS_ID)
        time.sleep(2)
        return IOS_ID not in self.simctl('spawn', 'launchctl', 'list')

    def log(self):
        with open(self.path) as f:
            return f.read()

    def _stop_log(self):
        if self.stream:
            self.stream.terminate()

    def clean(self):
        self.alive = False
        self._stop_log()
        self.simctl('uninstall', IOS_ID, check=False)


class Run:
    def __init__(self, device):
        self.device = device
        self.failed = 0
        self.passed = 0

    def check(self, name, ok, detail=''):
        self.passed += ok
        self.failed += not ok
        print(f"{'PASS' if ok else 'FAIL'} {name} {detail}".rstrip(), flush=True)
        return ok

    def wait(self, text, seconds):
        end = time.time() + seconds
        while time.time() < end:
            if re.search(text, self.device.log()):
                return True
            time.sleep(1)
        return False

    def drive(self, mode):
        failed = self.failed
        self._drive(mode)
        if self.failed > failed:
            print('\n'.join(l for l in self.device.log().splitlines() if 'CORRIDOR_' in l), flush=True)

    def _drive(self, mode):
        device = self.device
        device.started = None
        device.install()
        device.launch()
        if not self.check(f'{mode}: the route starts', self.wait('CORRIDOR_STARTED', 60)):
            print(device.log())
            return
        self.check(f'{mode}: the device is found on the route',
                   self.wait('CORRIDOR_(BACKGROUND|STREAM) progress at=', 60))
        time.sleep(5)
        if mode == 'killed':
            self.check('killed: the process is gone', device.kill())
        elif mode == 'reopened':
            self.check('reopened: the process is gone', device.kill())
            before = len(device.log())
            device.launch()
            self.check('reopened: the route goes on', self.wait('CORRIDOR_RESUMED', 60))
            # Android may take more than 20 seconds to look.
            self.wait(r'CORRIDOR_RESUMED[\s\S]*CORRIDOR_LOG fence: entered', 60)
            time.sleep(5)
            fences = re.findall(r'CORRIDOR_LOG fence: (entered|left) \S+/(\w+),', device.log()[before:])
            self.check('reopened: reports the geofence the device is in, and no others',
                       set(fences) == {('entered', key) for key in (['0_0', '1_0'] if ROUTES else ['0'])}, str(fences))
        elif mode == 'swiped':
            self.check('swiped: the app is gone from the recent ones', device.swipe())
        elif mode == 'stopped':
            self.check('stopped: the process is gone', device.stop())
        elif mode == 'rebooted':
            self.check('rebooted: the device is back', device.reboot())
        mark = len(device.log())
        device.started = time.time()
        kind = 'STREAM' if mode == 'open' else 'BACKGROUND'
        arrived = self.wait(f'CORRIDOR_{kind} arrived ', LENGTH / SPEED + 120)
        # The stream reports what the app noticed itself, the background handler the rest.
        log = device.log()[mark if mode != 'open' else 0:]
        lines = re.findall(r'CORRIDOR_((?:BACKGROUND|STREAM|RESUMED|FAILED|NO_LOC).*)', log)
        print('\n'.join(f'    {line}' for line in lines), flush=True)

        events = re.findall(kind + r' (\w+) at=(\d+) off=(\w+) source=(\w+)', log)
        names = [name for name, *_ in events]
        others = [name for name in names if name != 'progress']
        self.check(f'{mode}: leaves once, returns once, arrives once',
                   others == ['offRoute', 'backOnRoute', 'arrived'], str(others))
        if ROUTES:
            told = [(name, route, previous) for name, route, previous in re.findall(
                kind + r' (\w+) at=.* route=(\w+) previous=(\w+)', log)
                if name != 'progress' or previous != 'null']
            self.check(f'{mode}: tells which route it is on', told == [
                ('progress', '1', '0'), ('offRoute', '1', 'null'),
                ('backOnRoute', '0', '1'), ('arrived', '0', 'null')], str(told))
        if arrived and others == ['offRoute', 'backOnRoute', 'arrived']:
            off, back = (events[names.index(n)] for n in ['offRoute', 'backOnRoute'])
            limit = 250 if mode == 'open' else 900
            self.check(f'{mode}: leaving is noticed within {limit} m',
                       off[2] != 'null' and int(off[2]) <= limit, f'({off[2]} m)')
            self.check(f'{mode}: joins again near 4000 m', 3500 <= int(back[1]) <= 5200,
                       f'({back[1]} m)')
        self.check(f'{mode}: progress is reported', names.count('progress') >= 3,
                   f"({names.count('progress')})")
        late = [int(n) for n in re.findall(kind + r' .* late=(-?\d+)', log)]
        self.check(f'{mode}: every event is handled within 8 s', all(n <= 8 for n in late), str(late))
        if mode != 'open':
            self.check(f'{mode}: everything came from geofences',
                       all(source == 'geofence' for *_, source in events))
        counts = [int(n) for n in re.findall(r'fences=(\d+)', log)]
        self.check(f'{mode}: never more than {MAX_FENCES} geofences', all(n <= MAX_FENCES for n in counts), str(counts))


def main():
    platform, name, modes = sys.argv[1], sys.argv[2], sys.argv[3:]
    build = '--no-build' not in modes
    modes = [m for m in modes if m not in ('--no-build', '--routes')] or (
        ['open', 'killed', 'reopened', 'swiped', 'stopped', 'rebooted'] if platform == 'android'
        else ['open', 'killed', 'reopened'])
    device = Android(name) if platform == 'android' else IOS(name)
    run_ = Run(device)
    try:
        if build:
            device.build()
        for mode in modes:
            run_.drive(mode)
    finally:
        device.clean()
    print(f'{run_.passed} passed, {run_.failed} failed')
    sys.exit(1 if run_.failed else 0)


if __name__ == '__main__':
    main()
