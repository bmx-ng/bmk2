#!/bin/sh
set -eu

bmk_dir=$(CDPATH= cd -- "$(dirname -- "$1")" && pwd)
bmk_path="$bmk_dir/$(basename -- "$1")"
sdk_root=$(CDPATH= cd -- "$bmk_dir/.." && pwd)
output_root=$2
fixture_dir=$(CDPATH= cd -- "$(dirname -- "$0")/fixtures" && pwd)
bcc_name=bcc
if test -x "$bmk_dir/bcc.exe"
then
	bcc_name=bcc.exe
fi

link_sdk_native_toolchains()
{
	target_root=$1
	for toolchain_name in MinGW32x64 MinGW32x86 MinGW32 llvm-mingw
	do
		if test -d "$sdk_root/$toolchain_name"
		then
			ln -s "$sdk_root/$toolchain_name" "$target_root/$toolchain_name"
		fi
	done
}

sdk_nm=
for nm_candidate in \
	"$sdk_root/MinGW32x64/bin/nm.exe" \
	"$sdk_root/MinGW32x64/bin/llvm-nm.exe" \
	"$sdk_root/MinGW32x64/bin/x86_64-w64-mingw32-nm.exe" \
	"$sdk_root/MinGW32x86/bin/nm.exe" \
	"$sdk_root/MinGW32x86/bin/i686-w64-mingw32-nm.exe" \
	"$sdk_root/MinGW32/bin/nm.exe" \
	"$sdk_root/llvm-mingw/bin/llvm-nm.exe" \
	"$sdk_root/llvm-mingw/bin/x86_64-w64-mingw32-nm.exe"
do
	if test -x "$nm_candidate"
	then
		sdk_nm=$nm_candidate
		break
	fi
done
if test -z "$sdk_nm"
then
	sdk_nm=$(command -v nm || true)
fi
if test -z "$sdk_nm"
then
	echo "a native symbol-table reader was not found in the SDK or PATH" >&2
	exit 1
fi

nm()
{
	nm_target=$1
	shift
	if test "$bcc_name" = bcc.exe && test -f "$nm_target.exe"
	then
		nm_target=$nm_target.exe
	fi
	"$sdk_nm" "$nm_target" "$@" | tr -d '\r'
}

mkdir -p "$output_root"
cp "$fixture_dir"/generic_*.bmx "$output_root/"

canonical_sdk="$output_root/canonical-sdk"
mkdir -p "$canonical_sdk/bin"
cp "$bmk_path" "$canonical_sdk/bin/bmk"
ln -s "$bmk_dir/$bcc_name" "$canonical_sdk/bin/$bcc_name"
ln -s "$sdk_root/mod" "$canonical_sdk/mod"
link_sdk_native_toolchains "$canonical_sdk"
for config_path in "$bmk_dir"/*.bmk
do
	ln -s "$config_path" "$canonical_sdk/bin/$(basename -- "$config_path")"
done
test ! -e "$canonical_sdk/bin/bcc2"
default_root="$output_root/default-canonical"
mkdir -p "$default_root"
cp "$fixture_dir"/generic_*.bmx "$default_root/"
default_app="$default_root/default-canonical-app"
"$canonical_sdk/bin/bmk" makeapp -single -r -o "$default_app" "$default_root/generic_app.bmx"
"$default_app"
default_manifest=$(find "$default_root/.bmx" -name 'generic_app*.bmxbuild' -type f)
test -f "$default_manifest"
default_generated_c=$(find "$default_root/.bmx" -name 'generic_app*.c' -type f | head -n 1)
test -f "$default_generated_c"
printf '\n/* deliberate manifest digest mismatch */\n' >> "$default_generated_c"
default_repair_output=$("$canonical_sdk/bin/bmk" makeapp -single -r -o "$default_app" "$default_root/generic_app.bmx")
printf '%s' "$default_repair_output" | grep -q 'Processing:generic_app.bmx'
default_stable_output=$("$canonical_sdk/bin/bmk" makeapp -single -r -o "$default_app" "$default_root/generic_app.bmx")
if printf '%s' "$default_stable_output" | grep -Eq 'Processing:|Compiling:|Linking:'
then
	echo "manifest digest repair did not converge to a no-op build" >&2
	exit 1
fi

sh "$(dirname -- "$0")/run_bcc2_shared_import.sh" "$canonical_sdk/bin/bmk" "$output_root/shared-import"

# Application sources are confined to the main source directory by default.
# An explicit source root may safely widen that boundary without allowing
# source-unit or generated-header paths to retain parent traversal components.
source_root_case="$output_root/source-root"
cp -R "$fixture_dir/source_root" "$source_root_case"
source_root_app="$source_root_case/application"
source_root_default_log="$source_root_case/default-root.log"
if "$canonical_sdk/bin/bmk" makeapp -single -r -o "$source_root_app" "$source_root_case/app/main.bmx" >"$source_root_default_log" 2>&1
then
	echo "application source unexpectedly escaped the default source root" >&2
	exit 1
fi
grep -q 'BMKGEN048 quoted BlitzMax source is outside its source root' "$source_root_default_log"
grep -q -- '-source-root <directory>' "$source_root_default_log"

"$canonical_sdk/bin/bmk" makeapp -source-root "$source_root_case" -single -r -o "$source_root_app" "$source_root_case/app/main.bmx"
test "$("$source_root_app" | tr -d '\r\n')" = "source-root-v1"
source_root_stable_output=$("$canonical_sdk/bin/bmk" makeapp -source-root "$source_root_case" -single -r -o "$source_root_app" "$source_root_case/app/main.bmx")
if printf '%s' "$source_root_stable_output" | grep -Eq 'Processing:|Compiling:|Linking:'
then
	echo "configured application source root did not converge to a no-op build" >&2
	exit 1
fi

source_root_debug_app="$source_root_case/application-debug"
"$canonical_sdk/bin/bmk" makeapp -source-root "$source_root_case" -single -gdb -o "$source_root_debug_app" "$source_root_case/app/main.bmx"
test "$("$source_root_debug_app" | tr -d '\r\n')" = "source-root-v1"

sleep 1
cp "$fixture_dir/source_root_provider_v2.bmx" "$source_root_case/shared/provider.bmx"
source_root_incremental_output=$("$canonical_sdk/bin/bmk" makeapp -source-root "$source_root_case" -single -r -o "$source_root_app" "$source_root_case/app/main.bmx")
printf '%s' "$source_root_incremental_output" | grep -q 'Processing:provider.bmx'
if printf '%s' "$source_root_incremental_output" | grep -q 'Processing:main.bmx'
then
	echo "an implementation-only external source change rebuilt the application source" >&2
	exit 1
fi
test "$("$source_root_app" | tr -d '\r\n')" = "source-root-v2"

source_root_outside_log="$source_root_case/main-outside-root.log"
if "$canonical_sdk/bin/bmk" makeapp -source-root "$source_root_case/shared" -single -r -o "$source_root_app" "$source_root_case/app/main.bmx" >"$source_root_outside_log" 2>&1
then
	echo "main application source unexpectedly escaped the configured source root" >&2
	exit 1
fi
grep -q 'Application source is outside the configured source root' "$source_root_outside_log"

# A forced build must recover from valid manifests in separate application
# output roots that publish different C for the same cache key. This models a
# compiler upgrade interrupted after only part of a large application graph was
# regenerated. A normal build remains strict with the same compiler, while
# -a or a changed compiler can replace provisional manifests.
forced_root="$output_root/forced-conflict"
mkdir -p "$forced_root/forced_conflict"
forced_bmk="$bmk_path"
if test "$bcc_name" = bcc
then
	replacement_sdk="$output_root/compiler-replacement-sdk"
	mkdir -p "$replacement_sdk/bin"
	cp "$bmk_path" "$replacement_sdk/bin/bmk"
	ln -s "$sdk_root/mod" "$replacement_sdk/mod"
	for config_path in "$bmk_dir"/*.bmk
	do
		ln -s "$config_path" "$replacement_sdk/bin/$(basename -- "$config_path")"
	done
	BMK_TEST_REAL_BCC="$bmk_dir/bcc"
	export BMK_TEST_REAL_BCC
	write_compiler_wrapper()
	{
		printf '#!/bin/sh\n# compiler fixture %s\nexec "$BMK_TEST_REAL_BCC" "$@"\n' "$1" > "$2"
		chmod +x "$2"
	}
	replacement_compiler="$replacement_sdk/bin/bcc"
	write_compiler_wrapper A "$replacement_compiler"
	forced_bmk="$replacement_sdk/bin/bmk"
fi
cp "$fixture_dir/forced_conflict_app.bmx" "$forced_root/app.bmx"
cp "$fixture_dir/forced_conflict/shared.bmx" "$forced_root/forced_conflict/shared.bmx"
cp -R "$fixture_dir/forced_conflict/left" "$forced_root/forced_conflict/left"
cp -R "$fixture_dir/forced_conflict/right" "$forced_root/forced_conflict/right"
forced_app="$forced_root/application"
"$forced_bmk" makeapp -single -r -o "$forced_app" "$forced_root/app.bmx"
test "$("$forced_app" | tr -d '\r\n')" = "forced-specialization-conflict-ok"

forced_left_manifest=$(find "$forced_root/forced_conflict/left/.bmx" -name '*.bmxbuild' -type f)
forced_right_manifest=$(find "$forced_root/forced_conflict/right/.bmx" -name '*.bmxbuild' -type f)
forced_common_pair=$(awk '$1=="link" { print $2, $3 }' "$forced_left_manifest" "$forced_right_manifest" | sort | uniq -d)
test -n "$forced_common_pair"
forced_target_cache=${forced_common_pair%% *}
forced_other_pair=$(awk -v target="$forced_target_cache" '$1=="link" && $2!=target { print $2, $3; exit }' "$forced_left_manifest")
test -n "$forced_other_pair"
forced_other_cache=${forced_other_pair%% *}
forced_target_digest=$(awk -v key="$forced_target_cache" '$1=="file" && $2=="generic-specialization-c" && $4==key { print $3; exit }' "$forced_left_manifest")
forced_other_digest=$(awk -v key="$forced_other_cache" '$1=="file" && $2=="generic-specialization-c" && $4==key { print $3; exit }' "$forced_left_manifest")
test -n "$forced_target_digest"
test -n "$forced_other_digest"
inject_specialization_conflict()
{
	cp "$forced_root/forced_conflict/left/.bmx/.generics/units/$forced_other_cache.c" "$forced_root/forced_conflict/left/.bmx/.generics/units/$forced_target_cache.c"
	sed "s/file generic-specialization-c $forced_target_digest $forced_target_cache /file generic-specialization-c $forced_other_digest $forced_target_cache /" "$forced_left_manifest" > "$forced_left_manifest.tmp"
	mv "$forced_left_manifest.tmp" "$forced_left_manifest"
}
inject_specialization_conflict
touch "$forced_root/forced_conflict/left/.bmx/preserve-forced"

forced_conflict_output="$forced_root/conflict.log"
if "$forced_bmk" makeapp -single -r -o "$forced_app" "$forced_root/app.bmx" >"$forced_conflict_output" 2>&1
then
	echo "ordinary build unexpectedly accepted conflicting generated implementations" >&2
	exit 1
fi
grep -q 'BMKGEN038 conflicting generated implementations' "$forced_conflict_output"
grep -q "$forced_left_manifest" "$forced_conflict_output"
grep -q "$forced_right_manifest" "$forced_conflict_output"

forced_repair_output=$("$forced_bmk" makeapp -a -single -r -o "$forced_app" "$forced_root/app.bmx")
printf '%s\n' "$forced_repair_output"
test -e "$forced_root/forced_conflict/left/.bmx/preserve-forced"
test "$("$forced_app" | tr -d '\r\n')" = "forced-specialization-conflict-ok"

if test "$bcc_name" = bcc
then
	inject_specialization_conflict
	previous_version=$("$replacement_compiler" --version)
	write_compiler_wrapper B "$replacement_compiler.new"
	touch -r "$replacement_compiler" "$replacement_compiler.new"
	test "$(wc -c < "$replacement_compiler")" -eq "$(wc -c < "$replacement_compiler.new")"
	mv "$replacement_compiler.new" "$replacement_compiler"
	test "$("$replacement_compiler" --version)" = "$previous_version"

	replacement_output=$("$forced_bmk" makeapp -single -r -o "$forced_app" "$forced_root/app.bmx")
	test "$(printf '%s\n' "$replacement_output" | grep -c 'Processing:use.bmx')" -eq 2
	test "$("$forced_app" | tr -d '\r\n')" = "forced-specialization-conflict-ok"
	stable_output=$("$forced_bmk" makeapp -single -r -o "$forced_app" "$forced_root/app.bmx")
	if printf '%s' "$stable_output" | grep -Eq 'Processing:|Compiling:|Linking:'
	then
		echo "compiler replacement did not converge to a no-op build" >&2
		exit 1
	fi
fi

missing_sdk="$output_root/missing-bcc-sdk"
mkdir -p "$missing_sdk/bin"
cp "$bmk_path" "$missing_sdk/bin/bmk"
ln -s "$sdk_root/mod" "$missing_sdk/mod"
link_sdk_native_toolchains "$missing_sdk"
for config_path in "$bmk_dir"/*.bmk
do
	ln -s "$config_path" "$missing_sdk/bin/$(basename -- "$config_path")"
done
missing_output="$output_root/missing-bcc-output.txt"
if "$missing_sdk/bin/bmk" makeapp -single -r -o "$output_root/missing-bcc-app" "$output_root/generic_app.bmx" >"$missing_output" 2>&1
then
	echo "canonical-only bmk unexpectedly built without bin/bcc" >&2
	exit 1
fi
grep -q 'BMKGEN030 bcc compiler was not found' "$missing_output"

variant_root="$output_root/build-variants"
mkdir -p "$variant_root"
cp "$fixture_dir/generic_variant_app.bmx" "$variant_root/"
variant_source="$variant_root/generic_variant_app.bmx"
variant_release_path="$variant_root/generic-variant-release"
variant_debug_path="$variant_root/generic-variant-debug"
"$bmk_path" makeapp -bcc2 -single -r -o "$variant_release_path" "$variant_source"
"$variant_release_path"
"$bmk_path" makeapp -bcc2 -single -o "$variant_debug_path" "$variant_source"
"$variant_debug_path"
variant_release_manifest=$(find "$variant_root/.bmx" -name 'generic_variant_app.bmx.console.release.*.bmxbuild' -type f)
variant_debug_manifest=$(find "$variant_root/.bmx" -name 'generic_variant_app.bmx.console.debug.*.bmxbuild' -type f)
variant_release_cache=$(awk '$1 == "link" { print $2; exit }' "$variant_release_manifest")
variant_debug_cache=$(awk '$1 == "link" { print $2; exit }' "$variant_debug_manifest")
variant_release_identity=$(awk '$1 == "link" { print $3; exit }' "$variant_release_manifest")
variant_debug_identity=$(awk '$1 == "link" { print $3; exit }' "$variant_debug_manifest")
variant_release_source=$(awk '$1 == "link" { print $4; exit }' "$variant_release_manifest")
variant_debug_source=$(awk '$1 == "link" { print $4; exit }' "$variant_debug_manifest")
test "$variant_release_identity" = "$variant_debug_identity"
test "$variant_release_cache" != "$variant_debug_cache"
test "$variant_release_source" != "$variant_debug_source"

configuration_root="$output_root/configuration-transition"
mkdir -p "$configuration_root"
cp "$fixture_dir/configuration_transition.bmx" "$configuration_root/"
configuration_source="$configuration_root/configuration_transition.bmx"
configuration_app="$configuration_root/configuration-transition"
"$bmk_path" makeapp -single -r -o "$configuration_app" "$configuration_source"
test "$("$configuration_app" | tr -d '\r')" = "0"
"$bmk_path" makeapp -single -r -gdb -o "$configuration_app" "$configuration_source"
test "$("$configuration_app" | tr -d '\r')" = "1"
"$bmk_path" makeapp -single -r -o "$configuration_app" "$configuration_source"
test "$("$configuration_app" | tr -d '\r')" = "0"

app_path="$output_root/generic-app"
"$bmk_path" makeapp -bcc2 -single -r -gdb -o "$app_path" "$output_root/generic_app.bmx"
"$app_path"

# Missing specialization objects are repaired as one or more native worker
# batches. Cache sidecars are published only after every object in a batch has
# completed successfully.
parallel_specialization_object_count=$(find "$output_root/.bmx/.generics/objects" -name '*.o' -type f | wc -l | tr -d ' ')
test "$parallel_specialization_object_count" -gt 1
find "$output_root/.bmx/.generics/objects" \( -name '*.o' -o -name '*.bcc2key' \) -type f -delete
parallel_specialization_output=$("$bmk_path" makeapp -v -bcc2 -r -gdb -o "$app_path" "$output_root/generic_app.bmx")
printf '%s\n' "$parallel_specialization_output"
printf '%s\n' "$parallel_specialization_output" | grep -Eq 'bmk: generic specialization compilation: [0-9]+ ms \(([2-9]|[1-9][0-9]+) objects, [1-9][0-9]* parallel batches\)'
test "$(find "$output_root/.bmx/.generics/objects" -name '*.o' -type f | wc -l | tr -d ' ')" -eq "$parallel_specialization_object_count"
"$app_path"

manifest_count=$(find "$output_root/.bmx" -name 'generic_app*.bmxbuild' -type f | wc -l | tr -d ' ')
test "$manifest_count" -eq 1

quoted_root="$output_root/application-quoted"
mkdir -p "$quoted_root"
cp "$fixture_dir"/application_quoted_*.bmx "$quoted_root/"
quoted_app_path="$quoted_root/application-quoted-app"
"$bmk_path" makeapp -bcc2 -single -r -gdb -o "$quoted_app_path" "$quoted_root/application_quoted_app.bmx"
"$quoted_app_path"
quoted_manifest_count=$(find "$quoted_root/.bmx" -name 'application_quoted_*.bmxbuild' -type f | wc -l | tr -d ' ')
test "$quoted_manifest_count" -eq 3
quoted_common_count=$(nm "$quoted_app_path" | grep -Ec ' T _?application_application_quoted_app_ApplicationQuotedBase$')
test "$quoted_common_count" -eq 1
quoted_value_count=$(nm "$quoted_app_path" | grep -Ec ' T _?application_application_quoted_app_ApplicationQuotedValue$')
test "$quoted_value_count" -eq 1

# Recompile only the changed quoted unit when its exported interface and
# generic-template contract are byte-identical. Its importers still link the
# unit's newly compiled object and therefore observe the implementation edit.
sleep 1
cp "$fixture_dir/application_quoted_common_v2.bmx" "$quoted_root/application_quoted_common.bmx"
quoted_implementation_output=$("$bmk_path" makeapp -bcc2 -single -r -gdb -o "$quoted_app_path" "$quoted_root/application_quoted_app.bmx")
printf '%s\n' "$quoted_implementation_output"
printf '%s' "$quoted_implementation_output" | grep -q 'Processing:application_quoted_common.bmx'
if printf '%s' "$quoted_implementation_output" | grep -Eq 'Processing:application_quoted_(mid|app)\.bmx'
then
	echo "implementation-only quoted source change invalidated an importer" >&2
	exit 1
fi
"$quoted_app_path"

# An exported signature change invalidates the complete semantic import chain.
# The intermediate interface re-exports its quoted import, so consumers above
# it must also observe the changed transitive contract.
sleep 1
cp "$fixture_dir/application_quoted_common_v3.bmx" "$quoted_root/application_quoted_common.bmx"
quoted_interface_output=$("$bmk_path" makeapp -bcc2 -single -r -gdb -o "$quoted_app_path" "$quoted_root/application_quoted_app.bmx")
printf '%s\n' "$quoted_interface_output"
printf '%s' "$quoted_interface_output" | grep -q 'Processing:application_quoted_common.bmx'
printf '%s' "$quoted_interface_output" | grep -q 'Processing:application_quoted_mid.bmx'
printf '%s' "$quoted_interface_output" | grep -q 'Processing:application_quoted_app.bmx'
"$quoted_app_path"

quoted_interface_noop_output=$("$bmk_path" makeapp -bcc2 -single -r -gdb -o "$quoted_app_path" "$quoted_root/application_quoted_app.bmx")
if printf '%s' "$quoted_interface_noop_output" | grep -Eq 'Processing:|Compiling:|Linking:'
then
	echo "quoted interface rebuild did not settle" >&2
	exit 1
fi

# The same implementation-only boundary applies to debug configuration.
quoted_debug_root="$output_root/application-quoted-debug"
mkdir -p "$quoted_debug_root"
cp "$fixture_dir/application_quoted_app.bmx" "$fixture_dir/application_quoted_mid.bmx" "$quoted_debug_root/"
cp "$fixture_dir/application_quoted_common.bmx" "$quoted_debug_root/application_quoted_common.bmx"
quoted_debug_app="$quoted_debug_root/application-quoted-debug-app"
"$bmk_path" makeapp -bcc2 -single -d -gdb -o "$quoted_debug_app" "$quoted_debug_root/application_quoted_app.bmx"
sleep 1
cp "$fixture_dir/application_quoted_common_v2.bmx" "$quoted_debug_root/application_quoted_common.bmx"
quoted_debug_output=$("$bmk_path" makeapp -bcc2 -single -d -gdb -o "$quoted_debug_app" "$quoted_debug_root/application_quoted_app.bmx")
printf '%s' "$quoted_debug_output" | grep -q 'Processing:application_quoted_common.bmx'
if printf '%s' "$quoted_debug_output" | grep -Eq 'Processing:application_quoted_(mid|app)\.bmx'
then
	echo "debug implementation-only quoted source change invalidated an importer" >&2
	exit 1
fi
"$quoted_debug_app"

quoted_generic_root="$output_root/application-quoted-generic"
mkdir -p "$quoted_generic_root"
cp "$fixture_dir/application_quoted_generic_app.bmx" "$quoted_generic_root/app.bmx"
cp "$fixture_dir/application_quoted_generic_provider_v1.bmx" "$quoted_generic_root/application_quoted_generic_provider.bmx"
quoted_generic_app="$quoted_generic_root/application-quoted-generic-app"
"$bmk_path" makeapp -bcc2 -single -r -o "$quoted_generic_app" "$quoted_generic_root/app.bmx"
test "$("$quoted_generic_app" | tr -d '\r')" = "seed!"
sleep 1
cp "$fixture_dir/application_quoted_generic_provider_v2.bmx" "$quoted_generic_root/application_quoted_generic_provider.bmx"
quoted_generic_update_output=$("$bmk_path" makeapp -bcc2 -single -r -o "$quoted_generic_app" "$quoted_generic_root/app.bmx")
printf '%s\n' "$quoted_generic_update_output"
printf '%s' "$quoted_generic_update_output" | grep -q 'Processing:app.bmx'
printf '%s' "$quoted_generic_update_output" | grep -q 'Compiling generic specializations:app.bmx'
test "$("$quoted_generic_app" | tr -d '\r')" = "seed!!"

quoted_generic_noop_output=$("$bmk_path" makeapp -bcc2 -single -r -o "$quoted_generic_app" "$quoted_generic_root/app.bmx")
if printf '%s' "$quoted_generic_noop_output" | grep -Eq 'Processing:|Compiling:|Linking:'
then
	echo "quoted generic-template body rebuild did not settle" >&2
	exit 1
fi

# Adding and removing a generic template both change the published template
# contract, even when the importer does not currently specialize that symbol.
sleep 1
cp "$fixture_dir/application_quoted_generic_provider_v3.bmx" "$quoted_generic_root/application_quoted_generic_provider.bmx"
quoted_generic_add_output=$("$bmk_path" makeapp -bcc2 -single -r -o "$quoted_generic_app" "$quoted_generic_root/app.bmx")
printf '%s' "$quoted_generic_add_output" | grep -q 'Processing:app.bmx'
test "$("$quoted_generic_app" | tr -d '\r')" = "seed!!"
sleep 1
cp "$fixture_dir/application_quoted_generic_provider_v2.bmx" "$quoted_generic_root/application_quoted_generic_provider.bmx"
quoted_generic_remove_output=$("$bmk_path" makeapp -bcc2 -single -r -o "$quoted_generic_app" "$quoted_generic_root/app.bmx")
printf '%s' "$quoted_generic_remove_output" | grep -q 'Processing:app.bmx'
test "$("$quoted_generic_app" | tr -d '\r')" = "seed!!"

nested_root="$output_root/application-nested"
mkdir -p "$nested_root"
cp "$fixture_dir/application_nested_app.bmx" "$nested_root/"
cp -R "$fixture_dir/nested" "$nested_root/"
nested_app_path="$nested_root/application-nested-app"
"$bmk_path" makeapp -bcc2 -single -r -gdb -o "$nested_app_path" "$nested_root/application_nested_app.bmx"
"$nested_app_path"
nested_manifest_count=$(find "$nested_root" -path '*/.bmx/*.bmxbuild' -type f | wc -l | tr -d ' ')
test "$nested_manifest_count" -eq 3
nested_root_c=$(find "$nested_root/.bmx" -name 'application_nested_app*.c' -type f | head -1)
grep -Eq 'nested/left/.bmx/common\.bmx\.[^" ]+\.h' "$nested_root_c"
grep -Eq 'nested/right/.bmx/common\.bmx\.[^" ]+\.h' "$nested_root_c"
left_value_count=$(nm "$nested_app_path" | grep -Ec ' T _?application_application_nested_app_LeftNestedValue$')
right_value_count=$(nm "$nested_app_path" | grep -Ec ' T _?application_application_nested_app_RightNestedValue$')
test "$left_value_count" -eq 1
test "$right_value_count" -eq 1

# Exercise contract comparison after a parallel compiler batch. Two body-only
# edits rebuild and relink both leaves without regenerating their importer.
sleep 1
cp "$fixture_dir/application_nested_left_body.bmx" "$nested_root/nested/left/common.bmx"
cp "$fixture_dir/application_nested_right_body.bmx" "$nested_root/nested/right/common.bmx"
nested_body_output=$("$bmk_path" makeapp -bcc2 -r -gdb -o "$nested_app_path" "$nested_root/application_nested_app.bmx")
printf '%s\n' "$nested_body_output"
test "$(printf '%s' "$nested_body_output" | grep -c 'Processing:common.bmx')" -eq 2
if printf '%s' "$nested_body_output" | grep -q 'Processing:application_nested_app.bmx'
then
	echo "parallel quoted implementation changes invalidated their importer" >&2
	exit 1
fi
"$nested_app_path"

# Changing both exported signatures in the same parallel batch must invalidate
# their importer exactly once.
sleep 1
cp "$fixture_dir/application_nested_left_interface.bmx" "$nested_root/nested/left/common.bmx"
cp "$fixture_dir/application_nested_right_interface.bmx" "$nested_root/nested/right/common.bmx"
nested_interface_output=$("$bmk_path" makeapp -bcc2 -r -gdb -o "$nested_app_path" "$nested_root/application_nested_app.bmx")
printf '%s\n' "$nested_interface_output"
test "$(printf '%s' "$nested_interface_output" | grep -c 'Processing:common.bmx')" -eq 2
test "$(printf '%s' "$nested_interface_output" | grep -c 'Processing:application_nested_app.bmx')" -eq 1
"$nested_app_path"

# Include remains textual: changing included content regenerates its owner.
# The owner's exported contract is unchanged, so its separate importer does
# not require semantic regeneration.
include_root="$output_root/application-include"
mkdir -p "$include_root"
cp "$fixture_dir/application_include_app.bmx" "$fixture_dir/application_include_owner.bmx" "$include_root/"
cp "$fixture_dir/application_include_value_v1.bmx" "$include_root/application_include_value.bmx"
include_app_path="$include_root/application-include-app"
"$bmk_path" makeapp -bcc2 -single -r -o "$include_app_path" "$include_root/application_include_app.bmx"
test "$("$include_app_path" | tr -d '\r')" = "1"

# A comment-only edit refreshes the generation stamp even when generated C
# keeps its old timestamp. The following build must reuse that stamp.
sleep 1
printf "\n' Comment-only Include edit\n" >> "$include_root/application_include_value.bmx"
include_comment_output=$("$bmk_path" makeapp -bcc2 -single -r -o "$include_app_path" "$include_root/application_include_app.bmx")
printf '%s\n' "$include_comment_output"
printf '%s' "$include_comment_output" | grep -q 'Processing:application_include_owner.bmx'
include_noop_output=$("$bmk_path" makeapp -bcc2 -single -r -o "$include_app_path" "$include_root/application_include_app.bmx")
printf '%s\n' "$include_noop_output"
if printf '%s' "$include_noop_output" | grep -Eq 'Processing:application_include_(app|owner)\.bmx'
then
	echo "unchanged build regenerated a source after a comment-only Include edit" >&2
	exit 1
fi
test "$("$include_app_path" | tr -d '\r')" = "1"

sleep 1
cp "$fixture_dir/application_include_value_v2.bmx" "$include_root/application_include_value.bmx"
include_update_output=$("$bmk_path" makeapp -bcc2 -single -r -o "$include_app_path" "$include_root/application_include_app.bmx")
printf '%s\n' "$include_update_output"
printf '%s' "$include_update_output" | grep -q 'Processing:application_include_owner.bmx'
if printf '%s' "$include_update_output" | grep -q 'Processing:application_include_app.bmx'
then
	echo "implementation-only Include change invalidated the owner's importer" >&2
	exit 1
fi
test "$("$include_app_path" | tr -d '\r')" = "2"

# Imports discovered through textual Includes belong to the including build
# unit. Nested relative paths, inactive conditionals, and duplicate imports
# must still produce one ordered source dependency and a usable interface.
include_import_root="$output_root/application-include-source-import"
cp -R "$fixture_dir/include_source_import" "$include_import_root"
include_import_app="$include_import_root/include-source-import-app"
include_import_output=$("$bmk_path" makeapp -bcc2 -single -r -o "$include_import_app" "$include_import_root/main.bmx")
printf '%s\n' "$include_import_output"
test "$(printf '%s' "$include_import_output" | grep -c 'Processing:helper.bmx')" -eq 1
test "$("$include_import_app" | tr -d '\r\n')" = "included source import ok"

incbin_root="$output_root/application-incbin"
mkdir -p "$incbin_root"
cp "$fixture_dir/application_incbin_app.bmx" "$fixture_dir/application_incbin.dat" "$incbin_root/"
incbin_app_path="$incbin_root/application-incbin-app"
"$bmk_path" makeapp -bcc2 -single -r -o "$incbin_app_path" "$incbin_root/application_incbin_app.bmx"
test "$("$incbin_app_path" | tr -d '\r')" = "bcc root incbin application ok"
incbin_noop_output=$("$bmk_path" makeapp -bcc2 -single -r -o "$incbin_app_path" "$incbin_root/application_incbin_app.bmx")
if printf '%s' "$incbin_noop_output" | grep -Eq 'Processing:|Compiling:|Linking:'
then
	echo "unchanged root Incbin application was not a no-op" >&2
	exit 1
fi
sleep 1
touch "$incbin_root/application_incbin.dat"
incbin_touch_output=$("$bmk_path" makeapp -bcc2 -single -r -o "$incbin_app_path" "$incbin_root/application_incbin_app.bmx")
if printf '%s' "$incbin_touch_output" | grep -Eq 'Processing:|Compiling:|Linking:'
then
	echo "content-identical root Incbin touch was not a no-op" >&2
	exit 1
fi
sleep 1
printf 'changed\n' >> "$incbin_root/application_incbin.dat"
incbin_change_output=$("$bmk_path" makeapp -bcc2 -single -r -o "$incbin_app_path" "$incbin_root/application_incbin_app.bmx")
printf '%s' "$incbin_change_output" | grep -q 'Compiling:application_incbin_app.bmx.release.'
printf '%s' "$incbin_change_output" | grep -q 'incbin2.c'
printf '%s' "$incbin_change_output" | grep -q 'Linking:application-incbin-app'
if printf '%s' "$incbin_change_output" | grep -q 'Processing:application_incbin_app.bmx'
then
	echo "root Incbin content change unnecessarily regenerated semantic C" >&2
	exit 1
fi

include_incbin_root="$output_root/application-incbin-include"
cp -R "$fixture_dir/incbin_include" "$include_incbin_root"
include_incbin_app="$include_incbin_root/included-incbin-app"
"$bmk_path" makeapp -bcc2 -single -r -o "$include_incbin_app" "$include_incbin_root/main.bmx"
test "$("$include_incbin_app" | tr -d '\r')" = "bcc included incbin application ok"
include_incbin_c=$(find "$include_incbin_root/.bmx" -name 'main*.incbin2.c' -type f)
test -f "$include_incbin_c"
include_incbin_names=$(sed -n 's|// FILE : "\([^"]*\)".*|\1|p' "$include_incbin_c" | tr '\n' ' ')
test "$include_incbin_names" = "root.dat child.dat grandchild.dat "
test "$(grep -c 'INCBIN(_bb_main_' "$include_incbin_c")" -eq 3
include_incbin_noop_output=$("$bmk_path" makeapp -bcc2 -single -r -o "$include_incbin_app" "$include_incbin_root/main.bmx")
if printf '%s' "$include_incbin_noop_output" | grep -Eq 'Processing:|Compiling:|Linking:'
then
	echo "unchanged included Incbin application was not a no-op" >&2
	exit 1
fi
sleep 1
printf 'changed\n' >> "$include_incbin_root/parts/child.dat"
include_incbin_change_output=$("$bmk_path" makeapp -bcc2 -single -r -o "$include_incbin_app" "$include_incbin_root/main.bmx")
printf '%s' "$include_incbin_change_output" | grep -q 'incbin2.c'
printf '%s' "$include_incbin_change_output" | grep -q 'Linking:included-incbin-app'
if printf '%s' "$include_incbin_change_output" | grep -q 'Processing:main.bmx'
then
	echo "included Incbin content change unnecessarily regenerated semantic C" >&2
	exit 1
fi
test "$("$include_incbin_app" | tr -d '\r')" = "bcc included incbin application ok"

include_incbin_debug_root="$output_root/application-incbin-include-debug"
cp -R "$fixture_dir/incbin_include" "$include_incbin_debug_root"
include_incbin_debug_app="$include_incbin_debug_root/included-incbin-debug-app"
"$bmk_path" makeapp -bcc2 -single -gdb -o "$include_incbin_debug_app" "$include_incbin_debug_root/main.bmx"
test "$("$include_incbin_debug_app" | tr -d '\r')" = "bcc included incbin application ok"
include_incbin_debug_c=$(find "$include_incbin_debug_root/.bmx" -name 'main*.incbin2.c' -type f)
test "$(grep -c 'INCBIN(_bb_main_' "$include_incbin_debug_c")" -eq 3

object_count=$(find "$output_root/.bmx/.generics/objects" -name '*.o' -type f | wc -l | tr -d ' ')
test "$object_count" -eq 92

implementation_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_First$')
test "$implementation_count" -eq 1
holder_implementation_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_Get$')
test "$holder_implementation_count" -eq 1
factory_create_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_Create$')
test "$factory_create_count" -eq 4
ordinary_constructor_object_new_count=$(nm "$app_path" | grep -Ec ' T _+brl_stringbuilder_TStringBuilder_New__Bstring_ObjectNew$')
test "$ordinary_constructor_object_new_count" -eq 1
factory_read_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_Read$')
test "$factory_read_count" -eq 5
base_method_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_GetBase$')
test "$base_method_count" -eq 2
derived_method_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_GetDerived$')
test "$derived_method_count" -eq 1
self_virtual_method_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_VirtualValue$')
test "$self_virtual_method_count" -eq 2
self_invoke_method_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_InvokeVirtual$')
test "$self_invoke_method_count" -eq 1
interface_method_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_Read$')
test "$interface_method_count" -eq 5
left_method_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_Left$')
test "$left_method_count" -eq 1
right_method_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_Right$')
test "$right_method_count" -eq 1
diamond_method_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_Diamond$')
test "$diamond_method_count" -eq 1
extra_method_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_Extra$')
test "$extra_method_count" -eq 2
struct_method_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_StructValue$')
test "$struct_method_count" -eq 1
nested_struct_new_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*TBuildOuter.*_New$')
test "$nested_struct_new_count" -eq 1
constructor_struct_new_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*TBuildConstructed_string_.*_New__A(0|1_.*|2)$')
test "$constructor_struct_new_count" -eq 4
constructor_struct_new_zero_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*TBuildConstructed_string_.*_New__A0$')
test "$constructor_struct_new_zero_count" -eq 1
constructor_struct_new_string_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*TBuildConstructed_string_.*_New__A1_string_[0-9a-f]{12}$')
test "$constructor_struct_new_string_count" -eq 1
constructor_struct_new_int_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*TBuildConstructed_string_.*_New__A1_int_[0-9a-f]{12}$')
test "$constructor_struct_new_int_count" -eq 1
constructor_struct_new_delegating_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*TBuildConstructed_string_.*_New__A2$')
test "$constructor_struct_new_delegating_count" -eq 1
constructor_struct_method_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_ConstructedValue$')
test "$constructor_struct_method_count" -eq 1
constructor_type_new_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*TBuildConstructedType.*_New__A1_string_[0-9a-f]{12}$')
test "$constructor_type_new_count" -eq 1
constructor_type_zero_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*TBuildConstructedType.*_New__A0_void_[0-9a-f]{12}$')
test "$constructor_type_zero_count" -eq 1
constructor_type_int_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*TBuildConstructedType.*_New__A1_int_[0-9a-f]{12}$')
test "$constructor_type_int_count" -eq 1
constructor_type_delegating_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*TBuildConstructedType.*_New__A2_string_int_[0-9a-f]{12}$')
test "$constructor_type_delegating_count" -eq 1
generic_routine_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_BuildIdentity_.*$')
test "$generic_routine_count" -eq 1
generic_overload_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_BuildOverload_.*$')
test "$generic_overload_count" -eq 2
generic_method_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*TBuildMethodBox_Select_.*$')
test "$generic_method_count" -eq 1
direct_base_method_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*TBuildDirectBase_Pick_.*$')
test "$direct_base_method_count" -eq 1
direct_derived_method_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*TBuildDirectDerived_Pick_.*$')
test "$direct_derived_method_count" -eq 1
direct_forward_method_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*TBuildDirectDerived_Forward_.*$')
test "$direct_forward_method_count" -eq 1
direct_struct_method_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*SBuildDirect_Read_.*$')
test "$direct_struct_method_count" -eq 1
constrained_type_method_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*TBuildReferenceBox.*_Read$')
test "$constrained_type_method_count" -eq 1
constrained_routine_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_BuildKeepReference_.*$')
test "$constrained_routine_count" -eq 1
transitive_generic_routine_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_BuildForward_.*$')
test "$transitive_generic_routine_count" -eq 1
scalar_expression_routine_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_BuildTransform_.*$')
test "$scalar_expression_routine_count" -eq 1
ordinary_dependency_routine_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_BuildViaPlain_.*$')
test "$ordinary_dependency_routine_count" -eq 1
sequential_body_routine_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_BuildAccumulate_.*$')
test "$sequential_body_routine_count" -eq 1
compound_assignment_routine_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_BuildCompound_.*$')
test "$compound_assignment_routine_count" -eq 2
managed_array_routine_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_BuildArrayRoundTrip_.*$')
test "$managed_array_routine_count" -eq 2
managed_array_slice_routine_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_BuildArraySlice_.*$')
test "$managed_array_slice_routine_count" -eq 2
expression_statement_routine_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_BuildStatement_.*$')
test "$expression_statement_routine_count" -eq 2
expression_statement_callee_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_BuildObserve_.*$')
test "$expression_statement_callee_count" -eq 2
throw_routine_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_BuildThrow_.*$')
test "$throw_routine_count" -eq 2
initialized_type_method_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*TBuildInitialized.*_Index$')
test "$initialized_type_method_count" -eq 1
index_getter_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*TBuildIndexBox.*_+_$')
test "$index_getter_count" -eq 2
index_read_routine_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_BuildIndexRead_.*$')
test "$index_read_routine_count" -eq 1
index_write_routine_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_BuildIndexWrite_.*$')
test "$index_write_routine_count" -eq 1
branch_body_routine_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_BuildChoose_.*$')
test "$branch_body_routine_count" -eq 1
while_body_routine_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_BuildLoop_.*$')
test "$while_body_routine_count" -eq 1
repeat_body_routine_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_BuildRepeat_.*$')
test "$repeat_body_routine_count" -eq 1
for_body_routine_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_BuildFor_.*$')
test "$for_body_routine_count" -eq 1
loop_control_routine_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_BuildControl_.*$')
test "$loop_control_routine_count" -eq 1
for_existing_routine_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_BuildForExisting_.*$')
test "$for_existing_routine_count" -eq 1
eachin_string_routine_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_BuildEachInString_.*$')
test "$eachin_string_routine_count" -eq 1
eachin_array_routine_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_BuildEachInArray_.*$')
test "$eachin_array_routine_count" -eq 1
eachin_static_routine_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_BuildEachInStatic_.*$')
test "$eachin_static_routine_count" -eq 1
eachin_iterator_routine_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_BuildEachInIterator_.*$')
test "$eachin_iterator_routine_count" -eq 1
eachin_iterable_routine_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_BuildEachInIterable_.*$')
test "$eachin_iterable_routine_count" -eq 1
eachin_legacy_routine_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_BuildEachInLegacy_.*$')
test "$eachin_legacy_routine_count" -eq 1
eachin_inherited_legacy_routine_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_BuildEachInInheritedLegacy_.*$')
test "$eachin_inherited_legacy_routine_count" -eq 1
eachin_legacy_type_routine_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_BuildEachInLegacyType_.*$')
test "$eachin_legacy_type_routine_count" -eq 1
eachin_legacy_interface_routine_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_BuildEachInLegacyInterface_.*$')
test "$eachin_legacy_interface_routine_count" -eq 1
eachin_legacy_ordinary_type_routine_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_BuildEachInLegacyOrdinaryType_.*$')
test "$eachin_legacy_ordinary_type_routine_count" -eq 1
eachin_legacy_ordinary_interface_routine_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_BuildEachInLegacyOrdinaryInterface_.*$')
test "$eachin_legacy_ordinary_interface_routine_count" -eq 1
eachin_legacy_ordinary_receivers_routine_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_BuildEachInLegacyOrdinaryReceivers_.*$')
test "$eachin_legacy_ordinary_receivers_routine_count" -eq 1
interface_call_routine_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_BuildInterfaceCall_.*$')
test "$interface_call_routine_count" -eq 1
inherited_interface_call_routine_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_BuildInheritedInterfaceCall_.*$')
test "$inherited_interface_call_routine_count" -eq 1
returned_interface_call_routine_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_BuildReturnedInterfaceCall_.*$')
test "$returned_interface_call_routine_count" -eq 1

second_output=$("$bmk_path" makeapp -bcc2 -single -r -gdb -o "$app_path" "$output_root/generic_app.bmx")
if printf '%s' "$second_output" | grep -q 'Processing:generic_app'
then
	echo "unchanged bcc2 application regenerated compiler output" >&2
	exit 1
fi
# A clean legacy-to-canonical dependency migration, or this test's deliberate
# switch between equivalent SDK path aliases, may compile native application or
# specialization objects and relink once while cache ownership converges. The
# compiler output must remain unchanged, and the following identical invocation
# must then be completely stable.
third_output=$("$bmk_path" makeapp -bcc2 -single -r -gdb -o "$app_path" "$output_root/generic_app.bmx")
if printf '%s' "$third_output" | grep -Eq 'Processing:generic_app|Compiling generic specialization|Compiling:generic_app|Linking:generic-app'
then
	echo "stabilized bcc2 application was rebuilt" >&2
	exit 1
fi

sleep 1
printf '\n' >> "$output_root/generic_file3.bmx"
include_output=$("$bmk_path" makeapp -bcc2 -single -r -gdb -o "$app_path" "$output_root/generic_app.bmx")
printf '%s' "$include_output" | grep -q 'Processing:generic_app'
printf '%s' "$include_output" | grep -q 'Linking:generic-app'
"$app_path"

object_path=$(find "$output_root/.bmx/.generics/objects" -name '*.o' -type f | head -n 1)
mv "$object_path" "$object_path.missing"
"$bmk_path" makeapp -bcc2 -single -r -gdb -o "$app_path" "$output_root/generic_app.bmx"
test -f "$object_path"
"$app_path"

implementation_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_First$')
test "$implementation_count" -eq 1
holder_implementation_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_Get$')
test "$holder_implementation_count" -eq 1
factory_create_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_Create$')
test "$factory_create_count" -eq 4
ordinary_constructor_object_new_count=$(nm "$app_path" | grep -Ec ' T _+brl_stringbuilder_TStringBuilder_New__Bstring_ObjectNew$')
test "$ordinary_constructor_object_new_count" -eq 1
factory_read_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_Read$')
test "$factory_read_count" -eq 5
base_method_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_GetBase$')
test "$base_method_count" -eq 2
derived_method_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_GetDerived$')
test "$derived_method_count" -eq 1
self_virtual_method_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_VirtualValue$')
test "$self_virtual_method_count" -eq 2
self_invoke_method_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_InvokeVirtual$')
test "$self_invoke_method_count" -eq 1
interface_method_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_Read$')
test "$interface_method_count" -eq 5
left_method_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_Left$')
test "$left_method_count" -eq 1
right_method_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_Right$')
test "$right_method_count" -eq 1
diamond_method_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_Diamond$')
test "$diamond_method_count" -eq 1
extra_method_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_Extra$')
test "$extra_method_count" -eq 2
struct_method_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_StructValue$')
test "$struct_method_count" -eq 1
nested_struct_new_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*TBuildOuter.*_New$')
test "$nested_struct_new_count" -eq 1
constructor_struct_new_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*TBuildConstructed_string_.*_New__A(0|1_.*|2)$')
test "$constructor_struct_new_count" -eq 4
constructor_struct_new_zero_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*TBuildConstructed_string_.*_New__A0$')
test "$constructor_struct_new_zero_count" -eq 1
constructor_struct_new_string_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*TBuildConstructed_string_.*_New__A1_string_[0-9a-f]{12}$')
test "$constructor_struct_new_string_count" -eq 1
constructor_struct_new_int_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*TBuildConstructed_string_.*_New__A1_int_[0-9a-f]{12}$')
test "$constructor_struct_new_int_count" -eq 1
constructor_struct_new_delegating_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*TBuildConstructed_string_.*_New__A2$')
test "$constructor_struct_new_delegating_count" -eq 1
constructor_struct_method_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_ConstructedValue$')
test "$constructor_struct_method_count" -eq 1
constructor_type_new_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*TBuildConstructedType.*_New__A1_string_[0-9a-f]{12}$')
test "$constructor_type_new_count" -eq 1
constructor_type_zero_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*TBuildConstructedType.*_New__A0_void_[0-9a-f]{12}$')
test "$constructor_type_zero_count" -eq 1
constructor_type_int_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*TBuildConstructedType.*_New__A1_int_[0-9a-f]{12}$')
test "$constructor_type_int_count" -eq 1
constructor_type_delegating_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*TBuildConstructedType.*_New__A2_string_int_[0-9a-f]{12}$')
test "$constructor_type_delegating_count" -eq 1
generic_routine_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_BuildIdentity_.*$')
test "$generic_routine_count" -eq 1
generic_overload_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_BuildOverload_.*$')
test "$generic_overload_count" -eq 2
generic_method_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*TBuildMethodBox_Select_.*$')
test "$generic_method_count" -eq 1
constrained_type_method_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*TBuildReferenceBox.*_Read$')
test "$constrained_type_method_count" -eq 1
constrained_routine_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_BuildKeepReference_.*$')
test "$constrained_routine_count" -eq 1
transitive_generic_routine_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_BuildForward_.*$')
test "$transitive_generic_routine_count" -eq 1
scalar_expression_routine_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_BuildTransform_.*$')
test "$scalar_expression_routine_count" -eq 1
ordinary_dependency_routine_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_BuildViaPlain_.*$')
test "$ordinary_dependency_routine_count" -eq 1
sequential_body_routine_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_BuildAccumulate_.*$')
test "$sequential_body_routine_count" -eq 1
compound_assignment_routine_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_BuildCompound_.*$')
test "$compound_assignment_routine_count" -eq 2
managed_array_routine_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_BuildArrayRoundTrip_.*$')
test "$managed_array_routine_count" -eq 2
branch_body_routine_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_BuildChoose_.*$')
test "$branch_body_routine_count" -eq 1
while_body_routine_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_BuildLoop_.*$')
test "$while_body_routine_count" -eq 1
repeat_body_routine_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_BuildRepeat_.*$')
test "$repeat_body_routine_count" -eq 1
for_body_routine_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_BuildFor_.*$')
test "$for_body_routine_count" -eq 1
loop_control_routine_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_BuildControl_.*$')
test "$loop_control_routine_count" -eq 1
for_existing_routine_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_BuildForExisting_.*$')
test "$for_existing_routine_count" -eq 1
eachin_string_routine_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_BuildEachInString_.*$')
test "$eachin_string_routine_count" -eq 1
eachin_array_routine_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_BuildEachInArray_.*$')
test "$eachin_array_routine_count" -eq 1
eachin_static_routine_count=$(nm "$app_path" | grep -Ec ' T _?bmx_gen_.*_BuildEachInStatic_.*$')
test "$eachin_static_routine_count" -eq 1

sdk_root=$(CDPATH= cd -- "$(dirname -- "$bmk_path")/.." && pwd)
module_test_root="$sdk_root/mod/bcc2manifesttest.mod"
if test -e "$module_test_root"
then
	echo "temporary bcc2 manifest-test module already exists: $module_test_root" >&2
	exit 1
fi
cleanup_module_test()
{
	rm -rf "$module_test_root"
}
trap cleanup_module_test 0 HUP INT TERM
mkdir -p "$module_test_root/owner.mod"
cp "$fixture_dir/module_specialization_owner.bmx" "$module_test_root/owner.mod/owner.bmx"
mkdir -p "$module_test_root/multisource.mod"
cp "$fixture_dir/module_multisource.bmx" "$module_test_root/multisource.mod/multisource.bmx"
cp "$fixture_dir/module_multisource_common.bmx" "$module_test_root/multisource.mod/module_multisource_common.bmx"
mkdir -p "$module_test_root/transitiveleaf.mod"
cp "$fixture_dir/module_transitive_leaf.bmx" "$module_test_root/transitiveleaf.mod/transitiveleaf.bmx"
mkdir -p "$module_test_root/transitiveconsumer.mod"
cp "$fixture_dir/module_transitive_consumer.bmx" "$module_test_root/transitiveconsumer.mod/transitiveconsumer.bmx"
mkdir -p "$module_test_root/applicationdependency.mod"
cp "$fixture_dir/module_application_dependency.bmx" "$module_test_root/applicationdependency.mod/applicationdependency.bmx"
mkdir -p "$module_test_root/closureowner.mod"
cp "$fixture_dir/module_closure_owner.bmx" "$module_test_root/closureowner.mod/closureowner.bmx"
mkdir -p "$module_test_root/includeimportowner.mod/parts"
cp "$fixture_dir/module_include_import_owner.bmx" "$module_test_root/includeimportowner.mod/includeimportowner.bmx"
cp "$fixture_dir/module_include_import_importer.bmx" "$module_test_root/includeimportowner.mod/parts/importer.bmx"
cp "$fixture_dir/module_include_import_helper.bmx" "$module_test_root/includeimportowner.mod/helper.bmx"

"$bmk_path" makemods -bcc2 -a -r bcc2manifesttest.includeimportowner
module_include_import_source="$output_root/module_include_import_app.bmx"
module_include_import_path="$output_root/module-include-import-app"
cp "$fixture_dir/module_include_import_app.bmx" "$module_include_import_source"
"$bmk_path" makeapp -bcc2 -single -r -o "$module_include_import_path" "$module_include_import_source"
test "$("$module_include_import_path" | tr -d '\r\n')" = "included module source import ok"

application_dependency_source="$output_root/module_application_dependency_app.bmx"
application_dependency_path="$output_root/module-application-dependency-app"
cp "$fixture_dir/module_application_dependency_app.bmx" "$application_dependency_source"
"$bmk_path" makeapp -bcc2 -single -r -o "$application_dependency_path" "$application_dependency_source"
application_dependency_manifest=$(find "$module_test_root/applicationdependency.mod" -maxdepth 1 -name 'applicationdependency.release.*.bmxbuild' -type f)
test -f "$application_dependency_manifest"
"$application_dependency_path"

transitive_module_output=$("$bmk_path" makemods -v -bcc2 -a -r BCC2ManifestTest.TransitiveConsumer)
printf '%s\n' "$transitive_module_output"
archive_announcement_count=$(printf '%s\n' "$transitive_module_output" | grep -c 'Archiving:')
test "$archive_announcement_count" -ge 2
last_archive_announcement=$(printf '%s\n' "$transitive_module_output" | awk '/Archiving:/{line=NR} END{print line+0}')
first_archive_completion=$(printf '%s\n' "$transitive_module_output" | awk '/bmk: archive timing/{print NR; exit}')
test "$first_archive_completion" -gt "$last_archive_announcement"
transitive_leaf_manifest=$(find "$module_test_root/transitiveleaf.mod" -maxdepth 1 -name 'transitiveleaf.release.*.bmxbuild' -type f)
transitive_consumer_manifest=$(find "$module_test_root/transitiveconsumer.mod" -maxdepth 1 -name 'transitiveconsumer.release.*.bmxbuild' -type f)
test -f "$transitive_leaf_manifest"
test -f "$transitive_consumer_manifest"

owner_module_build_output=$("$bmk_path" makemods -v -bcc2 -a -r -gdb bcc2manifesttest.owner)
printf '%s\n' "$owner_module_build_output"
owner_module_archive_identity=$(printf '%s\n' "$owner_module_build_output" | sed -n 's/.*bmk: archive timing owner\.release\..* input=\([0-9a-f][0-9a-f]*\).*/\1/p')
test "${#owner_module_archive_identity}" -eq 64
if test "$bcc_name" = bcc.exe
then
	printf '%s\n' "$owner_module_build_output" | grep -Eq 'ar(\.exe)?"? -rc .* @.*\.objects\.rsp'
	printf '%s\n' "$owner_module_build_output" | grep -Eq 'bmk: archive timing owner\.release\..* commands=1 '
fi
module_manifest_count=$(find "$module_test_root/owner.mod" -maxdepth 1 -name 'owner.release.*.bmxbuild' -type f | wc -l | tr -d ' ')
test "$module_manifest_count" -eq 1
module_object_count=$(find "$module_test_root/owner.mod/.generics/objects" -name '*.o' -type f | wc -l | tr -d ' ')
test "$module_object_count" -eq 1

"$bmk_path" makemods -bcc2 -a -r bcc2manifesttest.closureowner
closure_owner_interface=$(find "$module_test_root/closureowner.mod" -maxdepth 1 -name 'closureowner.release.*.i' -type f)
test -f "$closure_owner_interface"
grep -q 'Remember<T>:Closure<T()>(value:T)' "$closure_owner_interface"
grep -q 'Apply<T,R>:R(value:T,operation:Closure<R(value:T)>)' "$closure_owner_interface"
grep -q 'MakeAdder:Closure<Int(value:Int)>(amount%)' "$closure_owner_interface"
grep -q 'Invoke%(value%,operation:Closure<Int(value:Int)>)' "$closure_owner_interface"
grep -q 'OwnedReader:Closure<String()>&=mem:p(' "$closure_owner_interface"
closure_template_count=$(find "$module_test_root/closureowner.mod/.generics/templates" -name '*.bmxgt' -type f | wc -l | tr -d ' ')
test "$closure_template_count" -eq 2
closure_module_object_count=$(find "$module_test_root/closureowner.mod/.generics/objects" -name '*.o' -type f | wc -l | tr -d ' ')
test "$closure_module_object_count" -eq 1

closure_app_source="$output_root/module_closure_app.bmx"
closure_app_path="$output_root/module-closure-app"
cp "$fixture_dir/module_closure_app.bmx" "$closure_app_source"
closure_app_first_output=$("$bmk_path" makeapp -bcc2 -single -r -o "$closure_app_path" "$closure_app_source")
printf '%s\n' "$closure_app_first_output"
closure_app_compile_count=$(printf '%s' "$closure_app_first_output" | grep -c 'Compiling generic specialization')
test "$closure_app_compile_count" -eq 1
test "$("$closure_app_path" | tr -d '\r\n')" = "module-closure-owner-ok"

closure_app_second_output=$("$bmk_path" makeapp -bcc2 -single -r -o "$closure_app_path" "$closure_app_source")
if printf '%s' "$closure_app_second_output" | grep -Eq 'Processing:module_closure_app|Compiling generic specialization|Compiling:module_closure_app|Linking:module-closure-app'
then
	echo "unchanged Closure module consumer was rebuilt" >&2
	exit 1
fi

closure_module_object=$(find "$module_test_root/closureowner.mod/.generics/objects" -name '*.o' -type f)
test -n "$closure_module_object"
rm "$closure_module_object" "$closure_module_object.bcc2key"
closure_app_repair_output=$("$bmk_path" makeapp -bcc2 -single -r -o "$closure_app_path" "$closure_app_source")
printf '%s\n' "$closure_app_repair_output"
closure_app_repair_count=$(printf '%s' "$closure_app_repair_output" | grep -c 'Compiling generic specialization')
test "$closure_app_repair_count" -eq 1
test "$("$closure_app_path" | tr -d '\r\n')" = "module-closure-owner-ok"

"$bmk_path" makemods -bcc2 -a -r bcc2manifesttest.multisource
multisource_manifest_count=$(find "$module_test_root/multisource.mod" -name '*.bmxbuild' -type f | wc -l | tr -d ' ')
test "$multisource_manifest_count" -eq 2
multisource_common_interface=$(find "$module_test_root/multisource.mod/.bmx" -name 'module_multisource_common.bmx.release.*.i' -type f)
test -f "$multisource_common_interface"
grep -q 'MultiSourceCommonValue%()="bcc2manifesttest_multisource_MultiSourceCommonValue"' "$multisource_common_interface"
multisource_archive=$(find "$module_test_root/multisource.mod" -maxdepth 1 -name 'multisource.release.*.a' -type f)
nm "$multisource_archive" | grep -Eq ' T _?__bb_bcc2manifesttest_multisource_module_multisource_common$'

# A content-stable edit to a quoted module unit rebuilds only that unit. Its
# owner is invalidated only when the unit publishes a different interface or
# generic-template contract, and the graph must settle immediately.
sleep 1
touch "$module_test_root/multisource.mod/module_multisource_common.bmx"
multisource_refresh_output=$("$bmk_path" makemods -bcc2 -r bcc2manifesttest.multisource)
printf '%s\n' "$multisource_refresh_output"
printf '%s' "$multisource_refresh_output" | grep -q 'Processing:module_multisource_common.bmx'
if printf '%s' "$multisource_refresh_output" | grep -q 'Processing:multisource.bmx'
then
	echo "content-stable quoted module edit invalidated its owner" >&2
	exit 1
fi
multisource_noop_output=$("$bmk_path" makemods -bcc2 -r bcc2manifesttest.multisource)
if printf '%s' "$multisource_noop_output" | grep -Eq 'Processing:module_multisource|Compiling:module_multisource|Archiving:multisource'
then
	echo "unchanged multisource module owner was rebuilt after its quoted source stamp settled" >&2
	exit 1
fi

multisource_app_source="$output_root/module_multisource_app.bmx"
multisource_app_path="$output_root/module-multisource-app"
cp "$fixture_dir/module_multisource_app.bmx" "$multisource_app_source"
"$bmk_path" makeapp -bcc2 -single -r -o "$multisource_app_path" "$multisource_app_source"
multisource_result=$("$multisource_app_path" | tr -d '\r\n')
test "$multisource_result" = "42"

# A quoted module unit's interface is part of the module's transitive public
# contract. Rebuilding the module and its application in one invocation must
# invalidate both the module owner and an existing external consumer.
sleep 1
cp "$fixture_dir/module_multisource_common_v2.bmx" "$module_test_root/multisource.mod/module_multisource_common.bmx"
multisource_interface_output=$("$bmk_path" makeapp -bcc2 -single -r -o "$multisource_app_path" "$multisource_app_source")
printf '%s\n' "$multisource_interface_output"
printf '%s' "$multisource_interface_output" | grep -q 'Processing:module_multisource_common.bmx'
printf '%s' "$multisource_interface_output" | grep -q 'Processing:multisource.bmx'
printf '%s' "$multisource_interface_output" | grep -q 'Processing:module_multisource_app.bmx'
test "$("$multisource_app_path" | tr -d '\r\n')" = "42"

# -quick remains accepted for MaxIDE and script compatibility, but canonical
# builds must still scan quoted module source units for their dependencies.
sleep 1
touch "$multisource_app_source"
"$bmk_path" makeapp -quick -bcc2 -single -r -o "$multisource_app_path" "$multisource_app_source"
multisource_quick_result=$("$multisource_app_path" | tr -d '\r\n')
test "$multisource_quick_result" = "42"

module_app_source="$output_root/module_specialization_app.bmx"
module_app_path="$output_root/module-specialization-app"
cp "$fixture_dir/module_specialization_app.bmx" "$module_app_source"
module_app_object_count_before=$(find "$output_root/.bmx/.generics/objects" -name '*.o' -type f | wc -l | tr -d ' ')
module_first_output=$("$bmk_path" makeapp -bcc2 -single -r -gdb -o "$module_app_path" "$module_app_source")
printf '%s\n' "$module_first_output"
if printf '%s' "$module_first_output" | grep -q 'Compiling generic specialization'
then
	echo "application recompiled a module-owned specialization" >&2
	exit 1
fi
module_app_object_count_after=$(find "$output_root/.bmx/.generics/objects" -name '*.o' -type f | wc -l | tr -d ' ')
test "$module_app_object_count_after" -eq "$module_app_object_count_before"
"$module_app_path"
module_second_output=$("$bmk_path" makeapp -bcc2 -single -r -gdb -o "$module_app_path" "$module_app_source")
if printf '%s' "$module_second_output" | grep -Eq 'Processing:module_specialization_app|Compiling generic specialization|Compiling:module_specialization_app|Linking:module-specialization-app'
then
	echo "unchanged module-owned specialization application was rebuilt" >&2
	exit 1
fi

module_owned_object=$(find "$module_test_root/owner.mod/.generics/objects" -name '*.o' -type f)
test -n "$module_owned_object"
rm "$module_owned_object" "$module_owned_object.bcc2key"
module_repair_output=$("$bmk_path" makeapp -v -bcc2 -single -r -gdb -o "$module_app_path" "$module_app_source")
printf '%s\n' "$module_repair_output"
module_repair_compile_count=$(printf '%s' "$module_repair_output" | grep -c 'Compiling generic specialization')
test "$module_repair_compile_count" -eq 1
module_app_archive_identity=$(printf '%s\n' "$module_repair_output" | sed -n 's/.*bmk: archive timing owner\.release\..* input=\([0-9a-f][0-9a-f]*\).*/\1/p')
test "$module_app_archive_identity" = "$owner_module_archive_identity"
"$module_app_path"

module_specialization_count=$(nm "$module_app_path" | grep -Ec ' T _?bmx_gen_bcc2manifesttest_owner_TArchiveBox_string_.*_Set$')
test "$module_specialization_count" -eq 1
module_specialization_register_count=$(nm "$module_app_path" | grep -Ec ' T _?bmx_gen_bcc2manifesttest_owner_TArchiveBox_string_.*_register$')
test "$module_specialization_register_count" -eq 1

# cleanmods owns the hidden compiler-output directory but must not infer that a
# visible source directory named generics is disposable.
mkdir -p "$module_test_root/owner.mod/generics"
touch "$module_test_root/owner.mod/generics/keep.bmx"
"$bmk_path" cleanmods bcc2manifesttest.owner
test ! -e "$module_test_root/owner.mod/.generics"
test -f "$module_test_root/owner.mod/generics/keep.bmx"
test "$(find "$module_test_root/owner.mod" -maxdepth 1 -name 'owner.release.*.a' -type f | wc -l | tr -d ' ')" -eq 0
test "$(find "$module_test_root/owner.mod" -maxdepth 1 -name 'owner.release.*.i' -type f | wc -l | tr -d ' ')" -eq 0
test "$(find "$module_test_root/owner.mod" -maxdepth 1 -name 'owner.release.*.i2' -type f | wc -l | tr -d ' ')" -eq 0
module_rebuild_output=$("$bmk_path" makemods -v -bcc2 -r bcc2manifesttest.owner)
printf '%s\n' "$module_rebuild_output"
printf '%s' "$module_rebuild_output" | grep -q 'Processing:owner.bmx'
printf '%s' "$module_rebuild_output" | grep -Eq 'bmk: archive timing owner\.release\..* prepare=[0-9]+ ms wait=[0-9]+ ms command=[0-9]+ ms publish=[0-9]+ ms worker=[0-9]+ ms elapsed=[0-9]+ ms objects=[0-9]+ bytes=[0-9]+ commands=[0-9]+ input=[0-9a-f]{64}'
find "$module_test_root/owner.mod" -maxdepth 1 -name 'owner.release.*.a' -type f | grep -q .
find "$module_test_root/owner.mod" -maxdepth 1 -name 'owner.release.*.i2' -type f | grep -q .

cleanup_module_test
trap - 0 HUP INT TERM

sh "$(dirname -- "$0")/run_bcc2_generic_header_cache.sh" "$bmk_path" "$output_root/header-cache"

case "$(uname -s)" in
	MINGW*|MSYS*|CYGWIN*)
		lock_test=$(dirname -- "$0")/run_link_output_lock.ps1
		powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$(cygpath -aw "$lock_test")" \
			-Bmk "$(cygpath -aw "$bmk_path")"
		;;
	*) sh "$(dirname -- "$0")/run_link_response_isolation.sh" "$bmk_path" "$output_root/link-response-isolation" ;;
esac

echo "bmk bcc2 integration tests passed"
