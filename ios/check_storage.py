"""Fail the test build when a new on-device store isn't covered by deletion."""

from fnmatch import fnmatchcase
from pathlib import Path
import re

IOS = Path(__file__).resolve().parent
ROOT = re.compile(r"\.(applicationSupportDirectory|cachesDirectory|temporaryDirectory|documentDirectory|containerURL)\b")
APPEND = re.compile(r'\.appending\(path:\s*([^,\n]+)')
AREAS = {"applicationSupportDirectory": "support", "cachesDirectory": "cache",
         "temporaryDirectory": "temporary", "containerURL": "widget"}
INVENTORY = re.compile(r'\.(support|cache|temporary|widget)\("([^"]+)"\)')


def check() -> None:
    inventory = (IOS / "Coastal/RiderData.swift").read_text()
    stores = INVENTORY.findall(inventory)
    missing = []
    for folder in ["Coastal", "Shared", "Watch", "Widgets", "WatchComplications"]:
        for path in (IOS / folder).rglob("*.swift"):
            if path.name == "RiderData.swift":
                continue
            source = path.read_text()
            for root in ROOT.finditer(source):
                # Include the continuation line for TripStore, GarageStore and WidgetStore.
                code = " ".join(source[root.start():].splitlines()[:2])
                if code.startswith(".applicationSupportDirectory, withIntermediateDirectories:"):
                    continue  # BoardPhoto creates the parent of its registered file.
                match = APPEND.search(code)
                expression = match[1] if match else ""
                if expression.startswith("pack.cache") and "RegionPack.all.map" in inventory:
                    continue
                names = re.findall(r'"([^"]+)"', expression)
                area = AREAS.get(root[1])
                if not names or not all(any(kind == area and fnmatchcase(name, pattern)
                                            for kind, pattern in stores) for name in names):
                    missing.append(f"{path.name} {code[:110]}")
    if missing:
        raise SystemExit("Missing from RiderData deletion inventory:\n" + "\n".join(missing))


if __name__ == "__main__":
    check()
