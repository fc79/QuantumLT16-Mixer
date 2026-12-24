#!/bin/sh
# Runs all the tests: builds once, then one process for each suite, together.
cd "$(dirname "$0")" || exit 1
swift build --build-tests -q || exit 1
logs=$(mktemp -d)
pids=""
for suite in UCNetCoreTests DaemonLinkTests OutputModelTests; do
    swift test --skip-build --filter "^$suite\." > "$logs/$suite" 2>&1 &
    pids="$pids $!"
done
failed=0
for pid in $pids; do wait "$pid" || failed=1; done
grep -hE "error:|✘|↳ .*→|Test run with" "$logs"/* | sort -u
rm -r "$logs"
exit $failed
