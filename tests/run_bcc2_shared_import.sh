#!/bin/sh
# Two apps can publish different symbols into the same quoted source's .bmx files.
set -eu
bmk=$1
mkdir -p "$2"
root=$(CDPATH= cd -- "$2" && pwd)
mkdir "$root/nested"

cat > "$root/shared.inc.bmx" <<'BMX'
SuperStrict
Function Greeting:String()
    Return "Hello"
End Function
BMX
cat > "$root/first.bmx" <<'BMX'
SuperStrict
Framework BRL.StandardIO
Import "shared.inc.bmx"
Print Greeting()
BMX
cp "$root/first.bmx" "$root/second.bmx"

build()
{
    source_file=$1
    executable=$2
    shift 2
    "$bmk" makeapp -r -t console "$@" -o "$executable" "$source_file" > "$root/build.log" || {
        cat "$root/build.log" >&2
        exit 1
    }
    test "$("$executable" | tr -d '\r\n')" = Hello
}

# Switch both ways without cleaning, touching any input or waiting for the clock.
for app in first second first
do
    build "$root/$app.bmx" "$root/$app"
    grep -Fq 'Processing:shared.inc.bmx' "$root/build.log"
    build "$root/$app.bmx" "$root/$app"
    if grep -Eq 'Processing:|Compiling:|Linking:' "$root/build.log"
    then
        cat "$root/build.log" >&2
        echo "Repeated build of $app did not settle" >&2
        exit 1
    fi
done

# Changing only the executable name must not change the source namespace.
build "$root/first.bmx" "$root/renamed"
if grep -Fq 'Processing:shared.inc.bmx' "$root/build.log"
then
    echo "Output filename changed the imported source identity" >&2
    exit 1
fi

# A transitive import can also be shared through an explicit source root.
cat > "$root/nested/bridge.bmx" <<'BMX'
SuperStrict
Import "../shared.inc.bmx"
Function Message:String()
    Return Greeting()
End Function
BMX
cat > "$root/nested/third.bmx" <<'BMX'
SuperStrict
Framework BRL.StandardIO
Import "bridge.bmx"
Print Message()
BMX
cp "$root/nested/third.bmx" "$root/nested/fourth.bmx"
for app in third fourth
do
    build "$root/nested/$app.bmx" "$root/$app" -single -source-root "$root"
    grep -Fq 'Processing:bridge.bmx' "$root/build.log"
    grep -Fq 'Processing:shared.inc.bmx' "$root/build.log"
done

# The same application name can see a different relative source-unit path.
cp "$root/shared.inc.bmx" "$root/nested/shared.inc.bmx"
cp "$root/first.bmx" "$root/nested/same.bmx"
sed 's|Import "shared.inc.bmx"|Import "nested/shared.inc.bmx"|' "$root/first.bmx" > "$root/same.bmx"
build "$root/nested/same.bmx" "$root/inner"
build "$root/same.bmx" "$root/outer"
grep -Fq 'Processing:shared.inc.bmx' "$root/build.log"

echo "bcc2 shared import regression passed"
