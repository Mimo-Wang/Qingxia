#!/usr/bin/env python3
"""Patch KataGo v1.13.2-coreml1 sources for iPadOS build.

Two fixes:
  1) metalbackend.swift uses macOS-only Metal APIs (MTLCopyAllDevices,
     isLowPower, isRemovable). iOS only exposes MTLCreateSystemDefaultDevice().
  2) main.cpp defines the `Version` class methods required by analysis.cpp,
     but also defines a `main()` that clashes with the SwiftUI app entry.
     Rename `main()` so the file can compile as a source of Version symbols.

Idempotent: safe to run more than once.
"""
import sys
from pathlib import Path

ROOT = Path("katago/cpp")
swift_path = ROOT / "neuralnet/metalbackend.swift"
main_path = ROOT / "main.cpp"

# ---------- 1) metalbackend.swift ----------
text = swift_path.read_text(encoding="utf-8")
orig = text

old_print = '''        let devices = MTLCopyAllDevices()

        (0..<devices.count).forEach {
            print("Found Metal Device \\($0): \\(devices[$0].name) (isLowPower:\\(devices[$0].isLowPower), isRemovable:\\(devices[$0].isRemovable))")
        }'''
new_print = '''        if let device = MTLCreateSystemDefaultDevice() {
            print("Found Metal Device: \\(device.name)")
        }'''
text = text.replace(old_print, new_print)

old_init = '''        let context = MetalComputeContext.getInstance()
        let devices = MTLCopyAllDevices()

        // Validate the GPU index and return nil if invalid.
        guard (gpuIdx >= 0) && (gpuIdx < devices.count) else {
            return nil // Return nil if the provided GPU index is out of the devices range.
        }

        let device = devices[gpuIdx] // Select the GPU device based on the provided index.'''
new_init = '''        let context = MetalComputeContext.getInstance()
        // iOS exposes a single default Metal device. Any non-CoreML gpu idx
        // (including -1 fallback and 0/1) maps to that one device.
        guard gpuIdx < 100, let device = MTLCreateSystemDefaultDevice() else {
            return nil
        }'''
text = text.replace(old_init, new_init)

if text != orig:
    swift_path.write_text(text, encoding="utf-8")
    print("Patched metalbackend.swift for iOS")

remaining = [ln for ln in text.splitlines() if "MTLCopyAllDevices" in ln or "isLowPower" in ln or "isRemovable" in ln]
if remaining:
    print("WARNING: macOS-only Metal API still present:")
    for ln in remaining:
        print("  " + ln.strip())
    sys.exit(2)

# ---------- 2) main.cpp: rename main() ----------
mtext = main_path.read_text(encoding="utf-8")
morig = mtext
mtext = mtext.replace("int main(int argc, const char* const* argv)",
                      "int katago_disabled_main(int argc, const char* const* argv)")
if mtext != morig:
    main_path.write_text(mtext, encoding="utf-8")
    print("Renamed main() in main.cpp to katago_disabled_main")
else:
    print("main.cpp main() already renamed or pattern not found")

print("iOS patch complete")
