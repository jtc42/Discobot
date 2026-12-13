#!/usr/bin/env python3
"""Capture App Store screenshots from Discobot's Debug sample feed."""

import argparse
from datetime import datetime
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.request
from uuid import uuid4


ROOT = Path(__file__).resolve().parents[1]
PREVIEW_CONTENT = ROOT / "Discobot" / "Preview Content"
DEVICES = {
    "iphone": ("iPhone 18 Pro", {(1206, 2622)}),
    "iphone-max": ("iPhone 18 Pro Max", {(1320, 2868)}),
    "duo": ("iPhone Duo", {(2007, 2853), (2853, 2007)}),
}
# Item ID, output filename, zero-based current track, and fraction through that track.
SHOTS = (
    ("pl.pm-20e9f373919da0807da2b1e5c90f2ed2", "01-your-essentials", 0, 0.24),
    ("416305303", "02-ninja-tuna", 2, 0.57),
    ("1749493867", "03-infinite-health", 4, 0.33),
    ("pl.0809734db4b54d5eb7192a92a8cbf1c2", "04-atmospheres", 6, 0.76),
    ("1353205909", "05-life-on-planet-b", 8, 0.48),
)


def run(*arguments, capture=False):
    result = subprocess.run(arguments, check=True, text=True, capture_output=capture)
    return result.stdout.strip() if capture else None


def simctl(*arguments, capture=False):
    return run("xcrun", "simctl", *arguments, capture=capture)


def find_artwork(value, artwork):
    if isinstance(value, dict):
        attributes = value.get("attributes") or {}
        template = (attributes.get("artwork") or {}).get("url")
        if value.get("id") and template:
            artwork.setdefault(value["id"], template)
        for child in value.values():
            find_artwork(child, artwork)
    elif isinstance(value, list):
        for child in value:
            find_artwork(child, artwork)


def prepare_artwork(work):
    artwork = {}
    find_artwork(json.loads((PREVIEW_CONTENT / "SampleFeed.json").read_text()), artwork)
    previews = json.loads((PREVIEW_CONTENT / "SamplePreviews.json").read_text())
    for item_id, name, index, _ in SHOTS:
        if item_id not in artwork or index >= len(previews.get(item_id, [])):
            raise ValueError(f"Sample artwork or preview track is missing for {name}.")
        url = artwork[item_id].replace("{w}", "1600").replace("{h}", "1600")
        image = work / f"{name}.jpg"
        with urllib.request.urlopen(url, timeout=30) as response, image.open("wb") as file:
            shutil.copyfileobj(response, file)
        image_size(image)


def available_devices():
    return json.loads(simctl("list", "devices", "available", "-j", capture=True))["devices"]


def find_device(devices, name):
    matches = []
    for runtime, simulators in devices.items():
        version = re.search(r"\.iOS-(\d+)-(\d+)", runtime)
        if version:
            for device in simulators:
                if device["name"] == name:
                    rank = (device["state"] == "Booted", *map(int, version.groups()))
                    matches.append((rank, device))
    if not matches:
        raise ValueError(f"Create an available {name} in Xcode's Devices and Simulators.")
    matches.sort(key=lambda match: match[0], reverse=True)
    if len(matches) > 1 and matches[0][0] == matches[1][0]:
        raise ValueError(f"Multiple {name} simulators match. Boot the one to use or rename the duplicates.")
    return matches[0][1]


def image_size(path):
    output = run("/usr/bin/sips", "-g", "pixelWidth", "-g", "pixelHeight", path, capture=True)
    width = re.search(r"pixelWidth: (\d+)", output)
    height = re.search(r"pixelHeight: (\d+)", output)
    if not width or not height:
        raise ValueError(f"Couldn't read the image dimensions of {path}.")
    return int(width[1]), int(height[1])


def check_display(raw, key):
    name, expected = DEVICES[key]
    size = image_size(raw)
    if size not in expected:
        if key == "duo":
            raise ValueError(f"iPhone Duo captured {size[0]} × {size[1]}. Switch it to the inner display and run again with --device duo.")
        raise ValueError(f"{name} captured {size[0]} × {size[1]}. Use the simulator's portrait orientation.")


def screenshot_options(udid, key):
    if key != "duo":
        return []
    # The default display can be the outer screen even when the Duo is unfolded.
    ports = simctl("io", udid, "enumerate", capture=True)
    for screen in re.split(r"(?m)^\s*Screen ID:\s*", ports)[1:]:
        size = re.search(r"Pixel Size: \{(\d+),\s*(\d+)\}", screen)
        if size and tuple(map(int, size.groups())) in DEVICES["duo"][1]:
            screen_id = screen.splitlines()[0].strip()
            return [f"--display={screen_id}"]
    raise ValueError("The iPhone Duo inner screen isn't available. Switch to the inner display and retry with --device duo.")


def wait_for_card(marker, token, name):
    deadline = time.monotonic() + 20
    while time.monotonic() < deadline:
        if marker.exists() and marker.read_text() == token:
            return
        time.sleep(0.2)
    raise TimeoutError(f"{name} didn't appear. Check that the installed app is a Debug build with the sample feed.")


def capture_device(device, key, app, bundle_id, output, work):
    udid = device["udid"]
    print(f"Capturing {device['name']}", flush=True)
    if device["state"] != "Booted":
        simctl("boot", udid)
    simctl("bootstatus", udid, "-b")

    raw = work / "screen.png"
    options = screenshot_options(udid, key)
    simctl("io", udid, "screenshot", *options, raw)
    check_display(raw, key)
    simctl("install", udid, app)
    container = Path(simctl("get_app_container", udid, bundle_id, "data", capture=True))
    artwork = container / "tmp" / "DiscobotScreenshotArtwork.jpg"
    marker = container / "tmp" / "DiscobotScreenshotReady"
    destination = output / key
    destination.mkdir(parents=True, exist_ok=True)
    for item_id, name, index, progress in SHOTS:
        target = destination / f"{name}.jpg"
        if target.exists():
            raise ValueError(f"{target} already exists. Choose a new --output folder.")
        token = uuid4().hex
        shutil.copyfile(work / f"{name}.jpg", artwork)
        simctl(
            "launch", "--terminate-running-process", udid, bundle_id,
            "-UseSampleFeed", "YES", "-albumsOn", "YES", "-playlistsOn", "YES", "-stationsOn", "NO",
            "-ScreenshotItemID", item_id, "-ScreenshotToken", token,
            "-ScreenshotTrackIndex", str(index), "-ScreenshotTrackProgress", str(progress),
        )
        wait_for_card(marker, token, name)
        time.sleep(0.7)
        simctl("io", udid, "screenshot", *options, raw)
        check_display(raw, key)
        # App Store Connect accepts JPEG, which also strips the simulator PNG's alpha channel.
        run("/usr/bin/sips", "-s", "format", "jpeg", "-s", "formatOptions", "best",
            raw, "--out", target, capture=True)
        print(f"  {target}", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device", action="append", choices=DEVICES,
                        help="capture only this device, repeat to select multiple (default: all)")
    parser.add_argument("--output", type=Path, help="destination for the device folders")
    parser.add_argument("--app", type=Path, help="use an existing Debug simulator build instead of building")
    args = parser.parse_args()
    output = (args.output or Path(f"AppStoreScreenshots-{datetime.now():%Y%m%d-%H%M%S}")).resolve()

    devices = available_devices()
    selected = {key: find_device(devices, DEVICES[key][0]) for key in (args.device or DEVICES)}
    with tempfile.TemporaryDirectory(prefix="discobot-screenshots-") as directory:
        work = Path(directory)
        prepare_artwork(work)
        if args.app:
            app = args.app.resolve()
        else:
            derived = work / "build"
            run("xcrun", "xcodebuild", "-quiet", "-project", ROOT / "Discobot.xcodeproj",
                "-scheme", "Discobot", "-configuration", "Debug",
                "-destination", "generic/platform=iOS Simulator", "-derivedDataPath", derived, "build")
            app = derived / "Build" / "Products" / "Debug-iphonesimulator" / "Discobot.app"
        bundle_id = run("/usr/libexec/PlistBuddy", "-c", "Print :CFBundleIdentifier",
                        app / "Info.plist", capture=True)
        if not (app / "SampleFeed.json").is_file():
            raise ValueError(f"{app} doesn't contain the bundled sample feed. Use a Debug build.")
        for key, device in selected.items():
            capture_device(device, key, app, bundle_id, output, work)


if __name__ == "__main__":
    try:
        main()
    except subprocess.CalledProcessError as error:
        if error.stderr:
            print(error.stderr.strip(), file=sys.stderr)
        sys.exit(f"Screenshot capture stopped: {error}")
    except (OSError, ValueError) as error:
        sys.exit(f"Screenshot capture stopped: {error}")
