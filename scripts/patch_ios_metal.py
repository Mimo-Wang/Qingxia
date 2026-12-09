#!/usr/bin/env python3
"""Patch KataGo v1.13.2-coreml1 sources for iPadOS build (Eigen CPU backend).

The 2022 fork's Swift MPSGraph/CoreML backend is unreliable on modern iPadOS
(27.x): MPSGraph graph compilation of the b18 transformer network triggers
Swift fatalError / jetsam kills that produce no crash log. We switch to the
rock-solid pure-C++ Eigen backend instead (no Metal, no CoreML, no Swift
neural-net code).

Patches:
  1) main.cpp: rename main() to avoid clashing with the SwiftUI @main entry;
     keep the Version class symbols required by analysis.cpp.

Idempotent: safe to run more than once.
"""
from pathlib import Path

ROOT = Path("katago/cpp")
main_path = ROOT / "main.cpp"

# --- main.cpp: rename main() ---
mtext = main_path.read_text(encoding="utf-8")
morig = mtext
mtext = mtext.replace("int main(int argc, const char* const* argv)",
                      "int katago_disabled_main(int argc, const char* const* argv)")
if mtext != morig:
    main_path.write_text(mtext, encoding="utf-8")
    print("Renamed main() in main.cpp to katago_disabled_main")
else:
    print("main.cpp main() already renamed or pattern not found")

print("iOS patch complete (Eigen CPU backend)")
