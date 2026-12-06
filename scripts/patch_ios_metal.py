#!/usr/bin/env python3
"""Patch KataGo v1.13.2-coreml1 Metal backend for iOS.

The upstream file `cpp/neuralnet/metalbackend.swift` uses macOS-only Metal APIs
(MTLCopyAllDevices, isLowPower, isRemovable). iOS only exposes
MTLCreateSystemDefaultDevice(). This script rewrites those spots so the
backend compiles for iPadOS. It is idempotent (safe to run twice).
"""
import sys
from pathlib import Path

path = Path(sys.argv[1]) if len(sys.argv) > 1 else Path("katago/cpp/neuralnet/metalbackend.swift")
text = path.read_text(encoding="utf-8")
orig = text

# 1) printDevices(): replace macOS-only device enumeration + properties.
old_print = '''        let devices = MTLCopyAllDevices()

        (0..<devices.count).forEach {
            print("Found Metal Device \\($0): \\(devices[$0].name) (isLowPower:\\(devices[$0].isLowPower), isRemovable:\\(devices[$0].isRemovable))")
        }'''
new_print = '''        if let device = MTLCreateSystemDefaultDevice() {
            print("Found Metal Device: \\(device.name)")
        }'''
text = text.replace(old_print, new_print)

# 2) init(descriptor:...): select the only available device on iOS.
old_init = '''        let context = MetalComputeContext.getInstance()
        let devices = MTLCopyAllDevices()

        // Validate the GPU index and return nil if invalid.
        guard (gpuIdx >= 0) && (gpuIdx < devices.count) else {
            return nil // Return nil if the provided GPU index is out of the devices range.
        }

        let device = devices[gpuIdx] // Select the GPU device based on the provided index.'''
new_init = '''        let context = MetalComputeContext.getInstance()
        // iOS exposes a single default Metal device; ignore gpuIdx beyond 0.
        guard gpuIdx == 0, let device = MTLCreateSystemDefaultDevice() else {
            return nil
        }'''
text = text.replace(old_init, new_init)

if text != orig:
    path.write_text(text, encoding="utf-8")
    print("Patched metalbackend.swift for iOS")
else:
    print("No changes (already patched or pattern not found)")

# sanity check: no macOS-only API should remain
remaining = [ln for ln in text.splitlines() if "MTLCopyAllDevices" in ln or "isLowPower" in ln or "isRemovable" in ln]
if remaining:
    print("WARNING: macOS-only API still present:")
    for ln in remaining:
        print("  " + ln.strip())
    sys.exit(2)
