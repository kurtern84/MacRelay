#!/bin/bash
set -euo pipefail
if [[ -x /opt/homebrew/bin/m4-dev ]]; then
    /opt/homebrew/bin/m4-dev check-job Apple/mirc
else
    umask 077
    M4_JOB=$(mktemp -d "${TMPDIR:-/tmp}/MacRelayTests.XXXXXXXX")
    export M4_JOB
    echo "Test directory: $M4_JOB"
    trap 'rm -f "$M4_JOB/qa-only.key" "$M4_JOB/qa-only.pem"' EXIT
fi
flags=(-O -swift-version 5 -parse-as-library -target "$(uname -m)-apple-macosx14.0")
if [[ "${1:-}" == tsan ]]; then flags+=(-sanitize=thread); fi
xcrun swiftc "${flags[@]}" -emit-module -emit-library -static -module-name MacRelayCore -emit-module-path "$M4_JOB/MacRelayCore.swiftmodule" MacRelayCore/Sources/MacRelayCore/*.swift -o "$M4_JOB/libMacRelayCore.a"
flags+=(-I "$M4_JOB" -L "$M4_JOB" -lMacRelayCore)
xcrun swiftc "${flags[@]}" Tests/TLS.swift -o "$M4_JOB/tls"
python3 -B Tests/tls.py
xcrun swiftc "${flags[@]}" MacRelay/LogManager.swift Tests/Logs.swift -o "$M4_JOB/logs-test"
"$M4_JOB/logs-test"
stores=(MacRelayiOS/IOSIRCStore.swift Tests/Isolation.swift)
xcrun swiftc "${flags[@]}" "${stores[@]}" Tests/Perf.swift -o "$M4_JOB/perf"
/usr/bin/time -l "$M4_JOB/perf" 2>&1 | tee "$M4_JOB/measurement.txt"
xcrun swiftc "${flags[@]}" "${stores[@]}" MacRelay/IRCStore.swift MacRelay/Models.swift MacRelay/IRCConnection.swift Tests/Exercise.swift -o "$M4_JOB/exercise"
python3 -B Tests/loop.py
