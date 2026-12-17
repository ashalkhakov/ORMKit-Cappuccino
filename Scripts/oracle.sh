#!/bin/sh
# Writes the oracle's answers (Scripts/oracle.m) into Tests/Fixtures: what
# ORMKit's own ORMRuntime answers of the fixtures, which the Objective-J
# ORMRuntime must answer too. Run after Scripts/fixtures.sh.
#   Scripts/oracle.sh [<directory with ORMRuntime.framework>]
# On GNUstep it builds against ORMKit installed (gnustep-config); on the Mac
# against the framework in the directory (default: ../NativeORM2's build).
set -e
here=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
if [ "$(uname)" = Darwin ]; then
    products=$(cd "${1:-$here/../NativeORM2/build/DerivedData/Build/Products/Debug}" && pwd)
    clang -fobjc-arc -Wall -Werror -F"$products" -framework ORMRuntime -framework ODataKit -framework ODataService -framework Foundation -framework CoreData \
        -Wl,-rpath,"$products" "$here/Scripts/oracle.m" -o "$work/oracle"
else
    # gnustep-config's flags warn of what is no fault here (-Wall's
    # GNUstep extras): only errors stop it.
    clang $(gnustep-config --objc-flags) -fobjc-arc -w "$here/Scripts/oracle.m" -o "$work/oracle" \
        $(gnustep-config --base-libs) -lORMRuntime -lODataService -lODataKit -lCoreData -ldispatch
fi
"$work/oracle" "$here/Tests/Fixtures"
