#!/usr/bin/env python3
"""Checks Medical/Resources/Localizable.xcstrings against the application.

  Scripts/check-strings.py [--derived build/stage15-dd]

Every text the compiler found in the application, and every title the model
gives to the screen, must be in the catalog with a Russian translation that has
the same placeholders. Texts come from the .stringsdata files of a Debug build
(`SWIFT_EMIT_LOC_STRINGS`), so build first. `--catalog-only` checks the catalog
by itself and needs no build: `Tests/run.sh` does that.
"""
import argparse
import glob
import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
CATALOG = ROOT / "Medical/Resources/Localizable.xcstrings"
PLACEHOLDER = re.compile(r"%(?:(\d+)\$)?(lld|@)")


def placeholders(text):
    """Arguments by position, so a translation may put them in another order."""
    found = {}
    for index, match in enumerate(PLACEHOLDER.finditer(text), start=1):
        found[int(match[1] or index)] = match[2]
    return found


def values(localization):
    if "stringUnit" in localization:
        return {"": localization["stringUnit"]["value"]}
    return {form: unit["stringUnit"]["value"] for form, unit in localization["variations"]["plural"].items()}


def model_titles():
    """Fixed words of the model, shown through `String.localized()`."""
    titles = {"Unnamed", "Untitled Note"}
    block = re.compile(r"(?:var title: String|func journalTitle\([^)]*\) -> String) \{\n(.*?)\n\s*\}\n\s*\}", re.S)
    for path in (ROOT / "Medical/Model").glob("*.swift"):
        for body in block.findall(path.read_text()):
            # Lower case is the server's wording, never on screen.
            titles.update(re.findall(r'case [^:\n]+: "([A-Z][^"\\]*)"', body))
    return titles


def built_texts(derived):
    pattern = f"{ROOT / derived}/Build/Intermediates.noindex/Medical.build/Debug/Medical.build/**/*.stringsdata"
    texts = set()
    for path in glob.glob(pattern, recursive=True):
        for entries in json.load(open(path)).get("tables", {}).values():
            texts.update(entry["key"] for entry in entries)
    return texts


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--derived", default="build")
    parser.add_argument("--catalog-only", action="store_true")
    options = parser.parse_args()

    strings = json.load(open(CATALOG))["strings"]
    problems = []

    for key, entry in strings.items():
        if entry.get("shouldTranslate") is False:
            continue
        russian = entry.get("localizations", {}).get("ru")
        if not russian:
            problems.append(f"no Russian: {key}")
            continue
        forms = values(russian)
        if "" not in forms and set(forms) != {"one", "few", "many", "other"}:
            problems.append(f"Russian needs one, few, many and other: {key}")
        for text in forms.values():
            if not text.strip():
                problems.append(f"empty Russian: {key}")
            if placeholders(text) != placeholders(key):
                problems.append(f"placeholders differ: {key} -> {text}")

    titles = model_titles()
    problems += [f"model title not in the catalog: {title}" for title in sorted(titles - set(strings))]

    if not options.catalog_only:
        texts = built_texts(options.derived)
        if not texts:
            sys.exit(f"No .stringsdata under {options.derived}: build Debug first.")
        problems += [f"not in the catalog: {text}" for text in sorted(texts - set(strings)) if re.search(r"[^\W\d_]", PLACEHOLDER.sub("", text))]
        for key in sorted(set(strings) - texts - titles):
            if re.sub(r" \[\w+\]$", "", key) not in titles:
                problems.append(f"no longer used: {key}")

    for problem in problems:
        print(problem)
    print(f"{len(strings)} texts, {len(problems)} problems")
    sys.exit(1 if problems else 0)


main()
