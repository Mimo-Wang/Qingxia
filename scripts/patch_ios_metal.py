#!/usr/bin/env python3
"""Patch KataGo v1.13.2-coreml1 sources for iPadOS build (Eigen CPU backend).

The 2022 fork's Swift MPSGraph/CoreML backend is unreliable on modern iPadOS
(27.x). We switch to the rock-solid pure-C++ Eigen backend instead.

Patches:
  1) main.cpp: rename main() to avoid clashing with the SwiftUI @main entry;
     keep the Version class symbols required by analysis.cpp.
  2) core/global.cpp + core/global.h: convert Global::fatalError() from
     exit(EXIT_FAILURE) into throwing std::runtime_error, so the in-process
     bridge's try/catch can capture the FATAL ERROR text and surface it on
     screen instead of the whole App dying with no log. A bare exit() kills
     the process without any crash signal (SIGABRT/SIGSEGV), which is exactly
     the "instant crash, no log" symptom. NORETURN is removed accordingly.

Idempotent: safe to run more than once.
"""
from pathlib import Path

ROOT = Path("katago/cpp")

# --- 1) main.cpp: rename main() ---
main_path = ROOT / "main.cpp"
mtext = main_path.read_text(encoding="utf-8")
morig = mtext
mtext = mtext.replace("int main(int argc, const char* const* argv)",
                      "int katago_disabled_main(int argc, const char* const* argv)")
if mtext != morig:
    main_path.write_text(mtext, encoding="utf-8")
    print("Renamed main() in main.cpp to katago_disabled_main")
else:
    print("main.cpp main() already renamed or pattern not found")

# --- 2) fatalError: exit() -> throw, so bridge can capture the error text ---
global_cpp = ROOT / "core" / "global.cpp"
gtext = global_cpp.read_text(encoding="utf-8")
gorig = gtext

old_impl = '''void Global::fatalError(const char* s)
{
  cout << "\\nFATAL ERROR:\\n" << s << endl;
  exit(EXIT_FAILURE);
}

void Global::fatalError(const string& s)
{
  cout << "\\nFATAL ERROR:\\n" << s << endl;
  exit(EXIT_FAILURE);
}'''

new_impl = '''extern "C" void qx_probe_stage(const char* tag);

void Global::fatalError(const char* s)
{
  cout << "\\nFATAL ERROR:\\n" << s << endl;
  std::string msg = std::string("FATAL ERROR: ") + std::string(s);
  qx_probe_stage(("fatalError: " + std::string(s)).c_str());
  throw std::runtime_error(msg);
}

void Global::fatalError(const string& s)
{
  cout << "\\nFATAL ERROR:\\n" << s << endl;
  qx_probe_stage(("fatalError: " + s).c_str());
  throw std::runtime_error(std::string("FATAL ERROR: ") + s);
}'''

if old_impl in gtext:
    gtext = gtext.replace(old_impl, new_impl)
    if "#include <stdexcept>" not in gtext:
        gtext = gtext.replace("#include <cstring>", "#include <cstring>\n#include <stdexcept>", 1)
    global_cpp.write_text(gtext, encoding="utf-8")
    print("Patched Global::fatalError to throw instead of exit()")
elif "throw std::runtime_error(std::string(\"FATAL ERROR: \")" in gtext:
    print("Global::fatalError already patched")
else:
    print("WARNING: fatalError pattern not found in global.cpp (unexpected)")

# --- 2b) global.h: drop NORETURN on fatalError declarations ---
global_h = ROOT / "core" / "global.h"
htext = global_h.read_text(encoding="utf-8")
horig = htext
htext = htext.replace("void fatalError(const char* s) NORETURN;",
                      "void fatalError(const char* s);")
htext = htext.replace("void fatalError(const std::string& s) NORETURN;",
                      "void fatalError(const std::string& s);")
if htext != horig:
    global_h.write_text(htext, encoding="utf-8")
    print("Removed NORETURN from fatalError declarations")
else:
    print("fatalError declarations already without NORETURN or pattern not found")

print("iOS patch complete (Eigen CPU backend + fatalError interception)")
