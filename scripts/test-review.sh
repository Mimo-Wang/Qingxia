#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out=$(mktemp -d)
trap 'rm -rf "${out:?}"' EXIT
c++ -std=c++17 -pthread Tests/QueueInBufTest.cpp -o "$out/queue"
"$out/queue"
core=(Qingxia/swift/GoBoard.swift Qingxia/swift/SGFTree.swift)
swiftc "${core[@]}" Tests/Tree.swift -o "$out/tree"
"$out/tree"
swiftc "${core[@]}" Qingxia/swift/ReviewAnalysis.swift Tests/ReviewTests.swift -o "$out/review"
"$out/review"
swiftc "${core[@]}" Qingxia/swift/Library.swift Tests/LibraryTests.swift -o "$out/library"
"$out/library"
echo 'Review regression tests passed'
