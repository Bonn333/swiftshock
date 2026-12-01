#!/usr/bin/env python3
"""Builds Licenses.json for the About screen from Package.resolved + .build/checkouts, plus the
Git submodules under Packages/SwiftShockKit (the AGPL-3.0 FlatBuffers schemas the Kit generates code from).

Run from the repo root after `swift package resolve` (scripts/generate.sh does this).
Usage: scripts/gen-licenses.py <output.json>

Each entry: identity, name, repositoryURL, version, revision, spdx, licenseFile, licenseText, noticeText.
Apache-2.0 requires shipping the NOTICE file when a package has one, so it is included verbatim.
"""
import glob
import json
import os
import re
import subprocess
import sys

KIT = "Packages/SwiftShockKit"


def first_file(directory, patterns):
    for pattern in patterns:
        hits = sorted(p for p in glob.glob(os.path.join(directory, pattern)) if os.path.isfile(p))
        if hits:
            return hits[0]
    return None


def read(path):
    return open(path, encoding="utf-8", errors="replace").read() if path else None


def spdx(text):
    """Best-effort SPDX id from the license text."""
    if not text:
        return "Unknown"
    t = " ".join(text.split())
    if "GNU AFFERO GENERAL PUBLIC LICENSE" in t and "Version 3" in t:
        return "AGPL-3.0"
    if "Apache License" in t and "Version 2.0" in t:
        return "Apache-2.0"
    if "Permission is hereby granted, free of charge" in t:
        return "MIT"
    if "Mozilla Public License" in t and "2.0" in t:
        return "MPL-2.0"
    if "Permission to use, copy, modify, and/or distribute this software" in t:
        return "ISC"
    if "Redistribution and use in source and binary forms" in t:
        return "BSD-3-Clause" if re.search(r"Neither the name|names of its contributors", t) else "BSD-2-Clause"
    return "Unknown"


def git(*args):
    return subprocess.run(["git", *args], capture_output=True, text=True, check=True).stdout.strip()


def kit_submodules():
    gitmodules = ".gitmodules"
    if not os.path.exists(gitmodules):
        return []
    # Several submodules can pin the same repo at different commits (e.g. the schemas for two firmware
    # generations). With the same license they become one entry that lists every revision.
    entries = {}
    for line in git("config", "-f", gitmodules, "--get-regexp", r"^submodule\..*\.path$").splitlines():
        key, path = line.split(" ", 1)
        if not path.startswith(KIT + "/"):
            continue
        url = git("config", "-f", gitmodules, key[:-len(".path")] + ".url")
        directory = path
        path = os.path.relpath(path, KIT)
        license_path = first_file(directory, ["LICENSE*", "LICENCE*", "COPYING*"])
        # Shipping code generated from these sources without their license is not an option.
        if not license_path:
            sys.exit(f"error: {directory} has no license file; run: git submodule update --init --recursive")
        repo = url.rstrip("/").split("/")[-1].removesuffix(".git")
        text = read(license_path)
        version = git("-C", directory, "describe", "--tags", "--always")
        revision = git("-C", directory, "rev-parse", "HEAD")
        same = entries.get((url, text))
        if same:
            same["version"] += f", {version}"
            same["revision"] += f", {revision}"
            continue
        taken = any(e["identity"] == repo.lower() for e in entries.values())
        entries[(url, text)] = {
            "identity": f"{repo.lower()}-{path.lower()}" if taken else repo.lower(),
            "name": repo,
            "repositoryURL": url,
            "version": version,
            "revision": revision,
            "spdx": spdx(text),
            "licenseFile": os.path.basename(license_path),
            "licenseText": text,
            "noticeText": read(first_file(directory, ["NOTICE*", "Notice*"])),
        }
    return list(entries.values())


def main():
    out = sys.argv[1]
    pins = json.load(open("Package.resolved")).get("pins", []) if os.path.exists("Package.resolved") else []
    entries = []
    for pin in pins:
        url = pin.get("location", "")
        state = pin.get("state", {})
        repo = url.rstrip("/").split("/")[-1]
        repo = repo[:-4] if repo.endswith(".git") else repo
        checkout = os.path.join(".build", "checkouts", repo)
        license_path = first_file(checkout, ["LICENSE*", "LICENCE*", "License*", "license*", "COPYING*"])
        notice_path = first_file(checkout, ["NOTICE*", "Notice*"])
        text = read(license_path)
        entries.append({
            "identity": pin["identity"],
            "name": repo,
            "repositoryURL": url,
            "version": state.get("version") or state.get("branch") or "",
            "revision": state.get("revision", ""),
            "spdx": spdx(text),
            "licenseFile": os.path.basename(license_path) if license_path else None,
            "licenseText": text,
            "noticeText": read(notice_path),
        })
        if text is None:
            print(f"warning: no license file for {pin['identity']} ({checkout})", file=sys.stderr)

    entries.extend(kit_submodules())
    entries.sort(key=lambda e: e["name"].lower())
    with open(out, "w", encoding="utf-8") as f:
        json.dump(entries, f, indent=2, ensure_ascii=False)
    summary = ", ".join(
        f"{e['name']} {e['version']} {e['spdx']}{' +NOTICE' if e['noticeText'] else ''}" for e in entries
    )
    print(f"Licenses.json: {len(entries)} package(s): {summary}")


if __name__ == "__main__":
    main()
