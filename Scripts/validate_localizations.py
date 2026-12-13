"""Check the compiled localization tables in the archived Vela app."""

import json
import plistlib
import subprocess
import sys
from pathlib import Path


def read_strings(path):
    return json.loads(subprocess.check_output(["plutil", "-convert", "json", "-o", "-", str(path)]))


app = Path(sys.argv[1])
info = plistlib.loads((app / "Info.plist").read_bytes())
languages = set(info["CFBundleLocalizations"])
if info["CFBundleDevelopmentRegion"] not in languages:
    raise SystemExit("The development language is missing from CFBundleLocalizations.")

interface = json.loads(Path("Vela/Localizable.xcstrings").read_text(encoding="utf-8"))["strings"]
permission_keys = {key for key in info if key.endswith("UsageDescription")}
for language in sorted(languages):
    folder = app / f"{language}.lproj"
    labels = read_strings(folder / "Localizable.strings")
    for key in ("应用语言", "新建标签页", "搜索或输入网址", "无痕模式"):
        expected = interface[key]["localizations"][language]["stringUnit"]["value"]
        if labels.get(key) != expected:
            raise SystemExit(f"{language}: missing or incorrect UI translation for {key!r}.")
    prompts = read_strings(folder / "InfoPlist.strings")
    if permission_keys - prompts.keys() or any(not prompts[key].strip() for key in permission_keys):
        raise SystemExit(f"{language}: incomplete system permission translations.")

print(f"Verified interface and permission resources for {len(languages)} languages.")
