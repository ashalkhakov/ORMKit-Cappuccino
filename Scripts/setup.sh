#!/bin/sh
# Puts beside the sources what they are built and tested with: FreeCoreData
# for Cappuccino (its framework, the Foundation it is tested with, and its
# tools) and ODataKit for Cappuccino, from checkouts beside this one.
#   Scripts/setup.sh [<FreeCoreData-Cappuccino checkout> [<ODataKit-Cappuccino checkout>]]
set -e
here=$(cd "$(dirname "$0")/.." && pwd)
port=$(cd "${1:-$here/../FreeCoreData-Cappuccino}" && pwd)
odata=$(cd "${2:-$here/../ODataKit-Cappuccino}" && pwd)
[ -d "$port/Frameworks/Foundation" ] || { echo "run Scripts/use-local-foundation.sh in $port first" >&2; exit 1; }
mkdir -p "$here/Frameworks"
ln -sfn "$port/Frameworks/Foundation" "$here/Frameworks/Foundation"
ln -sfn "$port/CoreData" "$here/Frameworks/CoreData"
ln -sfn "$odata/ODataKit" "$here/Frameworks/ODataKit"
ln -sfn ../ORMRuntime "$here/Frameworks/ORMRuntime"
[ -e "$here/node_modules" ] || ln -s "$port/node_modules" "$here/node_modules"
echo "Frameworks/ is set up from $port and $odata"
