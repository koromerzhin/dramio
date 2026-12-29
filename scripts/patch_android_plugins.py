#!/usr/bin/env python3
"""Remplace proguard-android.txt (-dontoptimize refusé par AGP 9) par proguard-android-optimize.txt dans les plugins Gradle."""
import json
import os
import sys

cfg_path = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), '.dart_tool', 'package_config.json')
with open(cfg_path, encoding='utf-8') as f:
    packages = json.load(f)['packages']

patched = []
for pkg in packages:
    root = pkg['rootUri']
    if root.startswith('file://'):
        root = root[7:]
    for rel in ('android/build.gradle', 'android/build.gradle.kts'):
        path = os.path.join(root, rel)
        if not os.path.isfile(path):
            continue
        with open(path, encoding='utf-8') as f:
            content = f.read()
        if 'proguard-android.txt' not in content:
            continue
        updated = content.replace('proguard-android.txt', 'proguard-android-optimize.txt')
        if updated != content:
            with open(path, 'w', encoding='utf-8') as f:
                f.write(updated)
            patched.append(f"{pkg['name']}:{rel}")

print('Patched ProGuard files:', ', '.join(patched) if patched else 'none (already clean)')
