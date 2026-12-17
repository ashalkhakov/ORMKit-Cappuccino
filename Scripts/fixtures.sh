#!/bin/sh
# Writes Tests/Fixtures/<Model>/ again from ORMKit's sample models: what
# ormtool makes of each, the files ORMRuntime reads, and the Core Data model
# they are run against. ORMKit's tables are the port's input; ORMKit
# arbitrates what is made of them (Scripts/oracle.m). They are not
# committed: CI makes them from the ORMKit release ORMKit.pin names.
#   Scripts/fixtures.sh [<ORMKit sources>]
# ORMTOOL is ormtool (default: on the PATH, else the Mac's build in
# ../NativeORM2); on GNUstep MOMC is FreeCoreData's momc (default: on the
# PATH), on the Mac Xcode's is used where there is none.
set -e
here=$(cd "$(dirname "$0")/.." && pwd)
orm=$(cd "${1:-$here/../NativeORM2}" && pwd)
mac=$here/../NativeORM2/build/DerivedData/Build/Products/Debug
ormtool=${ORMTOOL:-$(command -v ormtool || echo "$mac/ormtool")}
[ -x "$ormtool" ] || { echo "no ormtool: set ORMTOOL" >&2; exit 1; }
[ "$(uname)" = Darwin ] && export DYLD_FRAMEWORK_PATH=$(dirname "$ormtool")
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# A model compiled for Cappuccino: its property lists XML. On the Mac
# FreeCoreData for Cappuccino's script does it with Xcode's momc; on
# GNUstep FreeCoreData's momc compiles it (one before 0.12.16 has no
# --xml) and plutil writes them so.
compile_model() {
    if [ "$(uname)" = Darwin ]; then
        "$here/../FreeCoreData-Cappuccino/Scripts/momc-for-cappuccino.sh" "$1" "$2"
        return
    fi
    rm -rf "$2"
    ${MOMC:-momc} "$1" "$2" >/dev/null  # the tool, not this function
    find "$2" \( -name '*.mom' -o -name 'VersionInfo.plist' \) | while IFS= read -r file; do
        plutil -convert xml1 "$file" >/dev/null
    done
}
# ORMKit's samples, and two of its test models whose rules use every kind
# of check but compare (Metamodel; SampleModel's value ranges).
for source in Samples/Company.orm Samples/University.orm Samples/Customers.orm Samples/Fleet.orm \
    ORMKitTests/Fixtures/ActiveFacts/Metamodel.orm ORMKitTests/Fixtures/NORMA/GenerationSamples/SampleModel.orm; do
    model=$(basename "$source" .orm)
    out="$here/Tests/Fixtures/$model"
    rm -rf "$out" && mkdir -p "$out"
    "$ormtool" coredata "$orm/$source" "$work/$model.xcdatamodeld" "$model" \
        --validation "$work/$model" >/dev/null
    compile_model "$work/$model.xcdatamodeld" "$out/$model.momd"
    cp "$work/$model/$model.ormplans" "$out/"
    flow=
    [ -e "$orm/Samples/$model.flow" ] && flow="--flow $orm/Samples/$model.flow"
    mkdir -p "$work/$model-forms"
    # ormtool xforms says 1 where a form is left out; what it writes is kept.
    "$ormtool" xforms "$orm/$source" "$work/$model-forms/" $flow >"$work/$model-forms.txt" 2>&1 || true
    for table in "$work/$model-forms"/*.ormform "$work/$model-forms"/*.ormflow; do
        [ -e "$table" ] && cp "$table" "$out/"
    done
    echo "$model: $(ls "$out" | tr '\n' ' ')"
done

# The models ORMKit's form tests are written over, as FORML in their source
# (static NSString *const ORM<Name> = @"...";): each built, and its forms,
# tables and Core Data model written as the samples' are.
python3 - "$orm/ORMKitTests/ORMFormDocumentTests.m" "$work/forml" <<'PYTHON'
import os, re, sys
source, out = sys.argv[1], sys.argv[2]
os.makedirs(out, exist_ok=True)
pattern = re.compile(r'static NSString \*const ORM([A-Za-z]+) = ((?:\s*@"(?:[^"\\]|\\.)*")+);')
for match in pattern.finditer(open(source).read()):
    text = ''.join(re.findall(r'@"((?:[^"\\]|\\.)*)"', match.group(2))).encode().decode('unicode_escape')
    if 'Form ' in text:
        open(os.path.join(out, match.group(1) + '.forml'), 'w').write(text)
PYTHON
for forml in "$work/forml"/*.forml; do
    model=$(basename "$forml" .forml)
    out="$here/Tests/Fixtures/Forms/$model"
    rm -rf "$out" && mkdir -p "$out"
    "$ormtool" build "$forml" "$work/$model.orm" >/dev/null
    "$ormtool" coredata "$work/$model.orm" "$work/$model.xcdatamodeld" "$model" --validation "$work/$model" >/dev/null
    compile_model "$work/$model.xcdatamodeld" "$out/$model.momd"
    cp "$work/$model/$model.ormplans" "$out/"
    mkdir -p "$work/$model-forms"
    "$ormtool" xforms "$work/$model.orm" "$work/$model-forms/" >"$work/$model-forms.txt" 2>&1 || true
    cp "$work/$model-forms"/*.ormform "$out/"
    echo "Forms/$model: $(ls "$out" | tr '\n' ' ')"
done
