#!/bin/sh
set -eu

if test "$#" -ne 2
then
	echo "usage: $0 <bmk> <output-root>" >&2
	exit 1
fi

case "$(uname -s):$(uname -m)" in
	Darwin:arm64) build_name=macos.arm64 ;;
	Darwin:x86_64) build_name=macos.x64 ;;
	Linux:aarch64) build_name=linux.arm64 ;;
	Linux:x86_64) build_name=linux.x64 ;;
	*) exit 0 ;;
esac

bmk_dir=$(CDPATH= cd -- "$(dirname -- "$1")" && pwd)
bmk="$bmk_dir/$(basename -- "$1")"
mkdir -p "$2"
root=$(CDPATH= cd -- "$2" && pwd)
real_linker=$(command -v g++)
export real_linker
cat > "$root/link-wrapper" <<'WRAPPER'
#!/bin/sh
set -eu
previous=
response=
for argument do
	case "$previous:$argument" in
		-filelist:*) response=$argument ;;
		*:*/ld.tmp|*:*/ld.rsp.bmk-tmp-*) response=$argument ;;
	esac
	previous=$argument
done
test -f "$response"
printf '%s\n' "$response" > "$link_case/response"
if test -n "${other_case:-}"
then
	for attempt in $(seq 1 200)
	do
		test -s "$other_case/response" && break
		sleep 0.1
	done
	test -s "$other_case/response"
	test "$response" != "$(cat "$other_case/response")"
fi
if test -n "${fail_link:-}"
then
	exit 1
fi
exec "$real_linker" "$@"
WRAPPER
chmod +x "$root/link-wrapper"

for name in first second
do
	dir="$root/$name"
	mkdir "$dir"
	printf 'SuperStrict\nFramework BRL.StandardIO\nPrint "%s"\n' "$name" > "$dir/app.bmx"
	# Warm the shared module build before running both links concurrently.
	"$bmk" makeapp -bcc2 -single -r -o "$dir/app" "$dir/app.bmx"
	printf 'setoption %s.gpp "%s"\n' "$build_name" "$root/link-wrapper" > "$dir/pre.bmk"
done

relink()
{
	dir=$1
	other=$2
	link_case="$dir" other_case="$other" "$bmk" makeapp -bcc2 -single -r -o "$dir/relinked" "$dir/app.bmx" > "$dir/build.log" 2>&1
}

relink "$root/first" "$root/second" &
first=$!
relink "$root/second" "$root/first" &
second=$!
result=0
wait "$first" || result=1
wait "$second" || result=1
if test "$result" -ne 0
then
	cat "$root/first/build.log" "$root/second/build.log" >&2
	exit 1
fi

for name in first second
do
	dir="$root/$name"
	test "$("$dir/relinked" | tr -d '\r')" = "$name"
	test ! -e "$(cat "$dir/response")"
done
test "$(cat "$root/first/response")" != "$(cat "$root/second/response")"

# A failed link must also discard its private response file.
dir="$root/first"
rm "$dir/response"
if fail_link=1 link_case="$dir" "$bmk" makeapp -bcc2 -single -r -o "$dir/failed" "$dir/app.bmx" > "$dir/failure.log" 2>&1
then
	echo "expected the wrapped linker to fail" >&2
	exit 1
fi
test ! -e "$(cat "$dir/response")"

echo "bmk parallel link response isolation regression passed"
