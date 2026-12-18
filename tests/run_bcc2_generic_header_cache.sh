#!/bin/sh
set -eu

if test "$#" -ne 2
then
	echo "usage: $0 <bmk> <output-root>" >&2
	exit 1
fi

bmk_dir=$(CDPATH= cd -- "$(dirname -- "$1")" && pwd)
bmk="$bmk_dir/$(basename -- "$1")"
sdk_root=$(CDPATH= cd -- "$bmk_dir/.." && pwd)
module_root="$sdk_root/mod/bcc2layouttest.mod"
app_root="$2/generic header cache"
mkdir -p "$2"
mkdir "$app_root"
mkdir "$module_root"
trap 'rm -rf "$module_root"' EXIT
trap 'exit 1' HUP INT TERM
mkdir "$module_root/base.mod" "$module_root/store.mod"

cat > "$module_root/base.mod/base.bmx" <<'BMX'
SuperStrict
Module Bcc2LayoutTest.Base

Type TBase
	Field marker:Int
End Type
BMX

cat > "$module_root/store.mod/store.bmx" <<'BMX'
SuperStrict
Module Bcc2LayoutTest.Store
Import Bcc2LayoutTest.Base

Type TOwner Extends TBase
	Field slot:Int
End Type

Type TWriter<T>
	Method Set(owner:TOwner, value:Int)
		owner.slot = value
	End Method
End Type
BMX

cat > "$app_root/app.bmx" <<'BMX'
SuperStrict
Framework BRL.StandardIO
Import Bcc2LayoutTest.Store

Local owner:TOwner = New TOwner
owner.marker = 17
Local writer:TWriter<String> = New TWriter<String>
writer.Set(owner, 42)
Print owner.marker + "," + owner.slot
BMX

app="$app_root/app"
build()
{
	"$bmk" makeapp -bcc2 -r -o "$app" "$app_root/app.bmx"
}

check_app()
{
	executable="$app"
	if test -f "$app.exe"
	then
		executable="$app.exe"
	fi
	result=$("$executable" | tr -d '\r\n')
	if test "$result" != "17,42"
	then
		echo "generic field write produced '$result', expected '17,42'" >&2
		exit 1
	fi
}

build
check_app
generic_source=$(find "$app_root/.bmx/.generics/units" -name '*.c' -type f)
test -f "$generic_source"
cp "$generic_source" "$app_root/original.c"

# Change the layout through a transitive module header while preserving the
# specialization identity and source. Before the fix the write missed slot.
sleep 1
cat > "$module_root/base.mod/base.bmx" <<'BMX'
SuperStrict
Module Bcc2LayoutTest.Base

Type TBase
	Field inserted:Byte Ptr
	Field marker:Int
End Type
BMX

case "$(uname -s)" in
	MINGW*|MSYS*|CYGWIN*)
		lock_test=$(dirname -- "$0")/check_generic_cache_key_lock.ps1
		powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$(cygpath -aw "$lock_test")" \
			-Bmk "$(cygpath -aw "$bmk")" -AppRoot "$(cygpath -aw "$app_root")"
		;;
	*) build ;;
esac
test "$(find "$app_root/.bmx/.generics/units" -name '*.c' -type f)" = "$generic_source"
cmp "$app_root/original.c" "$generic_source"
check_app

no_op=$(build)
if printf '%s\n' "$no_op" | grep -Eq 'Processing:|Compiling|Archiving:|Linking:'
then
	printf '%s\n' "$no_op" >&2
	echo "unchanged generic header cache was rebuilt" >&2
	exit 1
fi

rm -rf "$app_root/.bmx"
rm -f "$app" "$app.exe"
build
check_app
cmp "$app_root/original.c" "$generic_source"

echo "bcc2 generic header cache regression passed"
