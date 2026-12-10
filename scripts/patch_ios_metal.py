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
  3) command/analysis.cpp: QX_STAGE probes at every startup step, so a silent
     death inside MainCmds::analysis can be pinned to one step (the probe
     implementation lives in the App's BootProbe.mm).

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

# --- 3) analysis.cpp: 启动阶段探针 -------------------------------------------
# 目的：App 在「启动引擎」后静默消失时，能知道死在 MainCmds::analysis 的哪一步。
# 探针实现定义在 App 的 BootProbe.mm（qx_probe_stage），CI 里只做文本插入。
analysis_path = ROOT / "command" / "analysis.cpp"
atext = analysis_path.read_text(encoding="utf-8")

if "QX_STAGE" in atext:
    print("analysis.cpp startup probes already present")
else:
    replacements = [
        (
            '#include "../external/nlohmann_json/json.hpp"',
            '#include "../external/nlohmann_json/json.hpp"\n'
            '\n'
            '// QX: 启动探针（实现见 App 的 BootProbe.mm），用于定位启动阶段崩溃。\n'
            'extern "C" void qx_probe_stage(const char* tag);\n'
            '#define QX_STAGE(tag) qx_probe_stage(tag)',
        ),
        (
            '  Board::initHash();\n  ScoreValue::initTables();\n  Rand seedRand;',
            '  QX_STAGE("analysis: entered");\n'
            '  Board::initHash();\n  ScoreValue::initTables();\n  Rand seedRand;\n'
            '  QX_STAGE("analysis: board/hash/scorevalue/rand done");',
        ),
        (
            '  KataGoCommandLine cmd("Run KataGo parallel JSON-based analysis engine.");',
            '  QX_STAGE("analysis: creating KataGoCommandLine");\n'
            '  KataGoCommandLine cmd("Run KataGo parallel JSON-based analysis engine.");',
        ),
        (
            '    cmd.getConfig(cfg);\n  }\n  catch (TCLAP::ArgException &e)',
            '    cmd.getConfig(cfg);\n'
            '    QX_STAGE("analysis: command line parsed, config loaded");\n'
            '  }\n  catch (TCLAP::ArgException &e)',
        ),
        (
            '  cfg.applyAlias("numSearchThreadsPerAnalysisThread", "numSearchThreads");',
            '  cfg.applyAlias("numSearchThreadsPerAnalysisThread", "numSearchThreads");\n'
            '  QX_STAGE("analysis: config aliases applied");',
        ),
        (
            '  Logger logger(&cfg, logToStdoutDefault, logToStderrDefault);',
            '  QX_STAGE("analysis: creating Logger (log dir + log file)");\n'
            '  Logger logger(&cfg, logToStdoutDefault, logToStderrDefault);\n'
            '  QX_STAGE("analysis: Logger created");',
        ),
        (
            '  loadParams(cfg, defaultParams, defaultPerspective, C_EMPTY);',
            '  loadParams(cfg, defaultParams, defaultPerspective, C_EMPTY);\n'
            '  QX_STAGE("analysis: search params loaded");',
        ),
        (
            '    patternBonusTable = std::move(tables[0]);\n  }',
            '    patternBonusTable = std::move(tables[0]);\n  }\n'
            '  QX_STAGE("analysis: avoid pattern tables loaded");',
        ),
        (
            '    Setup::initializeSession(cfg);',
            '    Setup::initializeSession(cfg);\n'
            '    QX_STAGE("analysis: initializeSession done");',
        ),
        (
            '    nnEval = Setup::initializeNNEvaluator(',
            '    QX_STAGE("analysis: loading model + creating NNEvaluator");\n'
            '    nnEval = Setup::initializeNNEvaluator(',
        ),
        (
            '      Setup::SETUP_FOR_ANALYSIS\n    );',
            '      Setup::SETUP_FOR_ANALYSIS\n    );\n'
            '    QX_STAGE("analysis: NNEvaluator created (model + NN threads up)");',
        ),
        (
            '  //Check for unused config keys',
            '  QX_STAGE("analysis: about to check unused config keys");\n'
            '  //Check for unused config keys',
        ),
        (
            '  logger.write("Started, ready to begin handling requests");',
            '  QX_STAGE("analysis: analysis threads started, ready");\n'
            '  logger.write("Started, ready to begin handling requests");',
        ),
    ]
    applied = 0
    for old, new in replacements:
        if old in atext:
            atext = atext.replace(old, new, 1)
            applied += 1
        else:
            print("WARNING: analysis.cpp anchor not found: %r" % (old[:70],))
    analysis_path.write_text(atext, encoding="utf-8")
    print("Inserted %d/%d startup probes into analysis.cpp" % (applied, len(replacements)))
