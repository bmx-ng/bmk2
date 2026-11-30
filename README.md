# bmk2

`bmk2` is the BlitzMax NG build manager for the `bcc2` compiler. It discovers
source dependencies, invokes the compiler and native toolchain, builds modules,
and links applications.

Version 4 is developed separately from the production `bmk` 3.x series. It
requires a matching `bcc2` installation; an older `bmk` cannot discover or
build nested module namespaces introduced by bmk2.

## Building

`bmk.bmx` is the main source file. Build it as a non-GUI release application
using an existing BlitzMax NG installation:

```sh
mkdir -p build
/path/to/bmk makeapp -a -r -h -o ./build/bmk ./bmk.bmx
```

To build for a specific target, add the platform and CPU options:

```sh
/path/to/bmk makeapp -a -r -h -l macos -g arm64 -o ./build/bmk ./bmk.bmx
```

A threaded build of bmk2 can compile independent native and BlitzMax units in
parallel. The resulting executable may have an `.mt` suffix, which should be
removed when it is installed as `bin/bmk`.

## Installing

Back up the existing SDK tools before replacing them. Install the built
executable together with `core.bmk` and `make.bmk` in the BlitzMax `bin`
directory. Copy `resources/emscripten` to the SDK's `resources/emscripten`
directory. Install the matching bcc2 executable as `bin/bcc`. The bmk2
release script copies the full `resources` directory automatically.

Check the installed version with:

```sh
bmk -v
```

## Common commands

```sh
# Build a debug application
bmk makeapp -o app app.bmx

# Build a release application from clean generated output
bmk makeapp -clean -r -o app app.bmx

# Build all installed modules in release mode
bmk makemods -r

# Force a particular module and stale dependencies to rebuild
bmk makemods -a -r brl.collections

# Remove generated output for all installed modules
bmk cleanmods

# Remove generated output beneath one namespace
bmk cleanmods brl
```

Run `bmk` without arguments for the complete command-line usage guide.

## Emscripten

Install and activate a current Emscripten SDK release with the official
`emsdk` workflow, then source `emsdk_env.sh` in the shell running bmk. The
`custom.bmk` sample shows `emscripten.js.gcc`, `emscripten.js.gpp`, and
`emscripten.js.ar` options for a fixed SDK location. Without those options,
bmk finds `emcc`, `em++`, and `emar` on `PATH`.

```sh
git clone https://github.com/emscripten-core/emsdk.git
cd emsdk
./emsdk install latest
./emsdk activate latest
source ./emsdk_env.sh

# From the BlitzMax installation:
bin/bmk makeapp -l emscripten -g js -r -t console -o hello mod/brl.mod/tests/emscripten/hello.bmx
node hello.js
python3 -m http.server
```

The Emscripten target uses the single-threaded runtime and collector. Serve
the generated `.html`, `.js`, and `.wasm` files together over HTTP when testing
in a browser. The SDK archive and its cache should live outside the source
repositories. SDL3 is built from its bundled source using the Emscripten
configuration; see the `sdl3.mod` README. Browser builds use Asyncify with a
256 KiB Asyncify stack and a 1 MiB native stack by default.

Browser builds select a page from `resources/emscripten` based on the
application type. The default `-t console` page displays `Print` and error
output as text and has no canvas. Use `-t gui` for graphics applications; its
black release page has a canvas. A debug GUI build also has a collapsible
Output panel for standard output and errors. Output still goes to the browser's
developer console.
No application `pre.bmk` or HTML file is required. SDL3 applications can pass
`SDL_WINDOW_FILL_DOCUMENT` to `Graphics` to let the canvas fill the page.
To customize the page, place `web_shell.html` beside the application's
`.bmx` source. bmk picks it up automatically. It must provide a canvas,
assign it to `Module.canvas` for graphics applications, and include
Emscripten's `{{{ SCRIPT }}}` placeholder. An explicit `--shell-file` linker
option still takes precedence.

For example, build the ECS Asteroids game with `-t gui`:

```sh
bin/bmk makeapp -r -l emscripten -g js -t gui -o asteroids mod/ecs.mod/flecs.mod/examples/03_asteroids/asteroids.bmx
```

## Incremental quoted source builds

A quoted `Import "file.bmx"` is a separate generated source unit. An
implementation-only edit rebuilds that unit's object and relinks the target,
but does not regenerate its importers. If the compiler publishes a different
interface or generic-template contract, bmk regenerates the complete transitive
import chain. The same contract freshness crosses from quoted module sources to
applications which import that module.

`Include` remains textual: changing included source regenerates the including
unit. `Incbin` content is tracked as an owned native build input, so changed
data rebuilds its generated resource object and relinks the owning target
without turning an unchanged quoted import into a semantic dependency change.

## Nested module namespaces

bmk2 supports module names of arbitrary practical depth. Each directory ending
in `.mod` contributes one component, while the primary source retains the last
component's basename:

```text
one.mod/two.mod/three.mod/three.bmx  ->  One.Two.Three
```

Each component is a single BlitzMax identifier. Names are case-insensitive, and
two paths which differ only by case are an error. A `.mod` directory may be a
namespace-only container, and parent and child modules may coexist. Imports
always resolve one exact module; importing a parent does not import descendants.

## iOS

iOS builds use the Xcode selected by `xcode-select` and discover the current SDK
through `xcrun`; SDK paths and supported-version ranges are not embedded in bmk.
The generated Xcode project uses libc++, an asset-catalog application icon, a
launch storyboard, automatic signing, and an SDL3 entry point. When no target is
configured, bmk uses the selected SDK's minimum supported deployment target.

An ARM64 build targets a physical device by default. To compile for an
Apple-silicon Simulator, put this in the installed SDK's `bin/custom.bmk`:

```text
addoption ios.sdk "iphonesimulator"
```

`BMX_IOS_SDK` and `IPHONEOS_DEPLOYMENT_TARGET` are equivalent environment
fallbacks. Valid SDK values are `iphoneos` and `iphonesimulator`; `device` and
`simulator` are accepted aliases. Intel Simulator builds use `-g x64`. Native
objects and module archives are cached separately for device and Simulator, so
switching SDKs cannot reuse an incompatible ARM64 Mach-O slice.

Build an SDL3 or Max2D application and generate its Xcode project with:

```sh
bmk makeapp -a -l ios -g arm64 -o build/hello examples/ios/hello_sdl3.bmx
```

Inspect the physical iPhones and iPads visible to Xcode, including devices
available over Wi-Fi, with:

```sh
bmk deviceinfo -l ios
```

Add `-x` to build the generated project with Xcode, sign it, install it on a
physical device, and launch it:

```sh
bmk makeapp -a -x -l ios -g arm64 -o build/hello examples/ios/hello_sdl3.bmx
```

When exactly one paired, booted physical device is visible, bmk selects it
automatically. If Xcode can see more than one device over USB or Wi-Fi, select
one persistently in `bin/custom.bmk`:

```text
addoption ios.device "DEVICE_UDID"
```

For a temporary selection, set `IOS_DEVICE`. A device name is also accepted,
but its stable UDID is recommended. Simulators are not considered by this
physical-device deployment path.

For a Simulator build, select `iphonesimulator` first and then build the
generated project without signing:

```sh
xcodebuild -project build/hello.xcodeproj -scheme hello \
  -sdk iphonesimulator -configuration Debug \
  -derivedDataPath build/DerivedData CODE_SIGNING_ALLOWED=NO build
```

Open the generated `.xcodeproj` in Xcode to select and run a simulator. Xcode
must have the matching iOS platform/runtime installed (Xcode Settings >
Components) before it can compile the launch storyboard or run a Simulator.

For a physical device, set a unique bundle identifier and development team in
the application's `.settings` file:

```text
app.name=Hello iOS
app.package=org.example.hello-ios
app.version.name=1.0.0
app.version.code=1
app.orientation=landscape
app.fullscreen=true
app.launch.background=#000000
app.icon=assets/icon-1024.png
ios.launch.image=assets/launch-logo.png
ios.device.family=universal
ios.info.plist=ios/Info.extra.plist
ios.entitlements=ios/App.entitlements
ios.developer.team=ABCDE12345
```

`ios.bundle.identifier` can be used instead of `app.package` when Android and
iOS need different identifiers. Machine-specific defaults such as the team,
SDK, deployment target, and device can also be set as `ios.developer.team`,
`ios.sdk`, `ios.deployment.target`, and `ios.device` in `custom.bmk`. Application
settings take
precedence for project metadata. An explicit target must fall within the range
supported by the selected SDK. `app.icon` must name a square PNG; bmk writes
the 1024-pixel asset-catalog icon. The optional `ios.launch.image` setting names
a PNG displayed aspect-fitted inside the safe area of the launch screen.
`app.launch.background` accepts a `#RRGGBB` colour and defaults to black.
`app.fullscreen` defaults to `true`; set it to `false` when the application wants
the platform's normal system UI. `ios.device.family` accepts `iphone`, `ipad`, or
`universal`.

The generated Xcode project is managed by bmk and is refreshed during builds.
Put durable native configuration in source-controlled overlay files instead of
editing generated files. `ios.info.plist` names a plist whose root dictionary is
merged into the generated `Info.plist`; overlay values replace generated values
with the same key. `ios.entitlements` names a complete entitlements plist, which
is copied into the generated project and assigned to both build configurations.
Relative paths are resolved from the main `.bmx` source file. A full build is not
required after changing these settings. Entitlements enable capabilities such
as Game Center, iCloud, Sign in with Apple, and application groups. bmk copies
the configured file to `<project>.entitlements` beside the generated Xcode
project. If no source file is configured, bmk retains and reconnects an existing
generated entitlement file, including one created by Xcode. Keeping the
authoritative file with the application sources is recommended for reproducible
builds and source control.

## macOS

macOS builds likewise default to the minimum deployment target supported by the
`macosx` SDK selected by Xcode. Set `macos.deployment.target` in an application's
`.settings` file or with `addoption macos.deployment.target "13.0"` in
`custom.bmk` to require a newer version. `MACOSX_DEPLOYMENT_TARGET` is used as an
environment fallback. Explicit targets outside the selected SDK's supported
range are rejected before compilation.

A GUI build creates a complete `.app` bundle. Its identity, metadata,
capabilities and signing can be kept outside the generated bundle:

```text
app.name=Example Game
app.package=org.example.game
app.version.name=1.2.0
app.version.code=12
macos.bundle.identifier=org.example.game.macos
macos.icon=assets/Game.icns
macos.info.plist=macos/Info.extra.plist
macos.entitlements=macos/App.entitlements
macos.provisioning.profile=/path/to/Mac_Development.provisionprofile
macos.signing.identity=Apple Development: Developer Name (ABCDE12345)
macos.hardened.runtime=false
macos.signing.timestamp=false
```

`macos.bundle.identifier` overrides `app.package` when the Mac needs a distinct
identifier. `macos.info.plist` is a root-dictionary overlay with the same merge
rules as its iOS counterpart. `macos.icon` accepts an ICNS file; iOS and Android
continue to use the PNG named by `app.icon`. Relative paths are resolved from
the main source file.

When `macos.signing.identity` is set, bmk signs the finished bundle and verifies
the result after every build. The identity may be a certificate name, SHA-1
hash, or `-` for an ad-hoc development signature. A configured provisioning
profile is copied to `Contents/embedded.provisionprofile`, and the complete
plist named by `macos.entitlements` is supplied to `codesign`. Hardened runtime
and secure timestamps are optional because their requirements vary by
distribution method.

Certificate and profile choices are normally machine-local and application
specific. Put them in `<application>.signing.properties` beside the main
`.bmx` source and add that file to the application's ignore rules:

```properties
macos.signing.identity=Apple Development: Developer Name (ABCDE12345)
macos.provisioning.profile=/path/to/Mac_Development.provisionprofile
```

The same sidecar may contain the Android signing keys described below when an
application targets both platforms. Relative profile paths are resolved from
the directory containing the main source. For CI, the equivalent environment
variables are `MACOS_SIGNING_IDENTITY` and `MACOS_PROVISIONING_PROFILE`.
Tracked application `.settings` values remain supported, while
`addoption macos.signing.identity` and
`addoption macos.provisioning.profile` in `custom.bmk` provide machine-wide
defaults. Precedence is environment, application sidecar, application
`.settings`, then `custom.bmk`.

Game Center on macOS requires an explicit, Game Center-enabled Mac App ID, an
appropriate Mac development or distribution profile, and a signing certificate
whose private key is installed. A Developer ID signature cannot enable macOS
Game Center. Keep the profile path and signing identity in the untracked
application signing sidecar rather than committing machine-specific values or
setting a default that causes every macOS GUI application to be signed.

The application entitlements need Game Center and App Sandbox. Multiplayer also
requires both incoming and outgoing network connections:

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>com.apple.developer.game-center</key>
	<true/>
	<key>com.apple.security.app-sandbox</key>
	<true/>
	<key>com.apple.security.network.client</key>
	<true/>
	<key>com.apple.security.network.server</key>
	<true/>
</dict>
</plist>
```

App Store Connect must contain a macOS version whose version number matches
`app.version.name`, with Game Center enabled for that version. Game Center
configuration changes may take time to propagate.

Run Game Center test builds from the project output directory or install them in
`~/Applications` or `/Applications`. Do not launch a sandboxed Game Center app
from `/private/tmp`: the Game Center daemon may identify the app but omit its
bundle-version headers, causing a misleading server-communication error.

The generated metadata, profile, entitlements, signing, verification, and stale
signature removal paths have an isolated integration check:

```sh
tests/run_macos_application_configuration.sh /path/to/bin/bmk /new/test/output
```

## Configuration

An optional `bin/custom.bmk` can override compiler options. Its general form is:

```text
addccopt <name> <value>
```

Platform-specific forms include `addlinuxccopt`, `addwin32ccopt`, and
`addmacccopt`. Quote values containing spaces. The same commands can be placed
in BlitzMax line-comment pragmas, for example:

```blitzmax
'@bmk addccopt exceptions -fexceptions
```

On Linux and macOS, an optional `bin/config.bmk` supplies toolchain settings for
cross-compilation.

### Android

Android builds use the LLVM toolchain from a modern side-by-side NDK and the
Gradle project in `resources/android/android-project`. Keep the Android tools
outside the BlitzMax installation; bmk only needs their locations. The current
baseline is JDK 17, Android SDK 35, NDK r28c (`28.2.13676358`), Gradle 8.12 and
Android Gradle Plugin 8.7.3. Applications target API 35 and support API 21 or
newer.

`android.application.id` can override `app.package` when Android needs a
distinct identifier. When it is not set, the shared package remains the
default, so one portable settings file is sufficient. `app.version.code` must
be a positive integer for Android.

The recommended setup is to configure the SDK installation's `bin/custom.bmk`.
This keeps the Android toolchain selection with BlitzMax and works consistently
on macOS, Linux, and Windows. Use forward slashes in Windows paths:

```text
addoption android.java.home "/path/to/jdk-17"
addoption android.sdk "/path/to/Android/sdk"
addoption android.ndk.version "28.2.13676358"
addoption android.platform "21"
addoption android.sdk.target "35"
# Optional; select a device when more than one is connected.
addoption android.device "DEVICE_SERIAL"
```

`android.ndk.version`, `android.platform`, and `android.sdk.target` are optional.
bmk otherwise chooses the newest side-by-side NDK and SDK platform, with API 21
as the native minimum. If the NDK is installed outside the SDK, use its full
path instead:

```text
addoption android.ndk "/path/to/android-ndk"
```

The same configuration can be supplied through environment variables, which is
useful for CI or temporary overrides:

```sh
export JAVA_HOME=/path/to/jdk-17
export ANDROID_HOME=/path/to/Android/sdk
export ANDROID_NDK_VERSION=28.2.13676358  # optional; newest installed NDK otherwise
export ANDROID_PLATFORM=21               # optional; native minimum API
export ANDROID_SDK_TARGET=35              # optional; newest installed platform otherwise
export ANDROID_SERIAL=DEVICE_SERIAL       # optional; select among multiple devices
```

`ANDROID_SDK_ROOT` is also accepted for the SDK. For an NDK outside the SDK,
set `ANDROID_NDK_HOME` or `ANDROID_NDK_ROOT`. Configuration keys take precedence
over environment variables. Keep machine-specific paths in the installed SDK's
`bin/custom.bmk`, rather than a project file intended for source control.

Build an ARM64 debug APK with:

```sh
bmk makeapp -l android -g arm64v8a -o build/myapp app.bmx
```

The result is `build/myapp.apk`. Supported ABI selectors are `arm64v8a`,
`armeabiv7a`, `x86`, and `x64`. The generated Gradle project is placed beside
the output temporarily and contains the native library under the matching
`jniLibs` ABI directory. Generated configuration files are refreshed on every
build; a full build with `-a` recreates the entire disposable project.

Application-specific Android configuration belongs in the `.settings` file:

```text
app.fullscreen=true
app.launch.background=#000000
android.compile.sdk=35
android.target.sdk=35
android.min.sdk=21
android.manifest=android/AndroidManifest.extra.xml
android.resources=android/res
```

The SDK settings override the toolchain-derived defaults for the Gradle
application. `android.manifest` names a manifest overlay. Root and matching
element attributes override generated attributes; named permissions, features,
activities, services, receivers, providers, libraries, and metadata are merged,
while additional elements are appended. `android.resources` names a directory
copied over `app/src/main/res` after generated resources, allowing a project to
provide XML resources, drawables, localized strings, and other Android resource
variants. Relative paths are resolved from the main source file.

Android uses the BlitzMax rocket as its default launcher icon. To provide an
application-specific icon, add `app.icon` to the application's `.settings`
file:

```text
app.icon=assets/myapp-icon.png
```

The icon must be a square PNG. Relative paths are resolved from the directory
containing the main `.bmx` source file. bmk scales the source image into the
standard Android launcher-icon density variants.

Inspect the connected device with:

```sh
bmk deviceinfo -l android
```

With one authorized device connected, build, install, and launch a debug APK in
one step by adding `-x`:

```sh
bmk makeapp -x -l android -g arm64v8a -o build/myapp app.bmx
```

bmk uses `adb install -r` so an existing copy is updated, then starts the
configured package's `.BlitzMaxApp` activity. If several authorized devices are
connected, select one persistently with `android.device` in `bin/custom.bmk`, or
temporarily with `ANDROID_SERIAL`. Unauthorized and offline devices are reported
but are never selected. An unsigned release APK is not installed automatically.

Release signing is optional. For per-application configuration, create
`<application>.signing.properties` beside the main `.bmx` source and keep it out
of source control. This is the same sidecar used by optional macOS signing:

```properties
storeFile=/path/to/upload-keystore.jks
storePassword=keystore-password
keyAlias=upload
keyPassword=key-password
```

A relative `storeFile` is resolved from the directory containing the signing
properties file. When all four values are available, Gradle produces a signed
release APK and `-x` may install it:

```sh
bmk makeapp -a -r -x -l android -g arm64v8a -o build/myapp app.bmx
```

Machine-local `custom.bmk` options can provide or override individual values:

```text
addoption android.signing.keystore "/path/to/upload-keystore.jks"
addoption android.signing.key.alias "upload"
addoption android.signing.store.password "keystore-password"
addoption android.signing.key.password "key-password"
```

For CI and secret injection, the equivalent environment variables are
`ANDROID_KEYSTORE_PATH`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, and
`ANDROID_KEY_PASSWORD`. Precedence is environment, then the per-application
properties file, then `custom.bmk` as a machine-wide default. Avoid placing passwords in a tracked file;
bmk passes resolved credentials to Gradle through the build process environment
and does not copy them into the generated project.

The equivalent manual commands, substituting the configured package if changed,
are:

```sh
adb install -r build/myapp.apk
adb shell am start -n com.blitzmax.app/.BlitzMaxApp
```

### Module-local configuration

Since BMK2 4.04, a module may ship a `module.bmk` beside its main `.bmx` file. BMK executes it
before discovering that module's conditional imports, including when compiled
module artifacts already exist. No second module-local override file is needed.
Existing SDK `bin/custom.bmk` and application `pre.bmk` settings are visible to it.

For example, `module.bmk` can read an existing setting and default it locally:

```text
@define configurebackend
	local backend = globals.Get("example.backend")
	if backend == "" then backend = "both" end
	if backend ~= "both" and backend ~= "x11" and backend ~= "wayland" then
		error("Unsupported example.backend: " .. backend)
	end
	if backend ~= "wayland" then globals.AddC("user_defs", "example_x11") end
	if backend ~= "x11" then globals.AddC("user_defs", "example_wayland") end
@end
configurebackend
```

An application's `pre.bmk`, or the SDK's existing `custom.bmk`, can select:

```text
setoption example.backend x11
```

The module can use `?example_x11` / `?example_wayland` in its source imports and
ModuleInfo dependency options. Module-local `adddef`, `addccopt`, `addasmopt` and `addldopt` settings apply to
its compilation units; Lua can also set the `c_opts` and `cpp_opts` option lists.
Link options accompany the module into the final application. They do not change
the options of separately imported modules. Native options are additive to the
SDK's toolchain settings, not a replacement for them.

The script runs in the module directory and `%MODPATH%` identifies that directory.
Settings, option stacks and BMK command definitions are restored afterward.
Use configuration scripts to select build inputs; do not change the target
architecture, compiler toolchain or process environment, or perform compilation
side effects there. This is configuration scoping, not a security sandbox for Lua.
Module-local definitions also apply to quoted source files inside the module tree.

BMK fingerprints the script and its effective compiler/link/conditional options.
Changing or removing it rebuilds the module's sources. Application link tracking
also handles a module rebuilt separately through `makemods`, even when filesystem
timestamps fall in the same second. Successful builds publish `.module-config`
sidecars; keep those out of version control. A module without configuration keeps
its existing build behaviour. Switching a shared module's configuration affects
that SDK's cached module; concurrently building different configurations into the
same module directory is not supported.

Run `sh tests/run_module_config.sh /path/to/bin/bmk /new/test/output` for the
isolated integration fixtures.

## Bootstrap sources

`bmk makebootstrap` creates a clean source snapshot in `dist/bootstrap`, with
standalone native build scripts for bcc2 and bmk2. bmk2 requires
`bin/bootstrap2.cfg`; it does not fall back to the legacy configuration because
that would produce an incomplete bootstrap. An SDK can ship both configurations:
production bmk continues using `bootstrap.cfg`, while bmk2 uses its additional
compiler sources and dependencies from `bootstrap2.cfg`.

The generated scripts expect to be run from their respective `src/bcc` and
`src/bmk` directories. A clean-system integration check is available as:

```sh
tests/run_bootstrap.sh /path/to/sdk macos arm64
```

## Pico PIO sources

For the `pico` target, quoted `.pio` imports are part of the application source
graph. bmk asks the Pico SDK to assemble each imported file, generates a compact
program registry, and makes its named programs available through
`Pico.Hardware.PIO`. Changes to a `.pio` file are tracked by the CMake/Ninja
build rather than producing checked-in generated headers.

An installed pioasm is resolved through `pico.pioasm`, `PICO_PIOASM_DIR`, the
host `PATH`, or `~/.pico-sdk/tools`, in that order. When its CMake package
metadata is available, bmk passes that directory to the Pico SDK; otherwise the
SDK can build its matching pioasm itself.

## Pico application sources

Quoted `.bmx` imports are compiled as application-owned source units for Pico,
just as they are for desktop applications. bmk walks transitive imports in
dependency order, publishes each private compiler interface, and links every
generated C unit into the firmware. The application's `Framework` module is
available to every quoted source file. Nested sources, repeated basenames in
different directories, module imports, Incbin resources, and specialization
units retain their canonical application source identity.

Quoted C and C++ imports are also part of the Pico application and module
graphs. bmk passes `.c`, `.cc`, `.cpp`, and `.cxx` units to the Pico SDK CMake
target, validates explicitly imported headers, and preserves module `CC_OPTS`,
`C_OPTS`, `CPP_OPTS`, `LD_OPTS`, and lexical import options. Compiler options
remain attached to their owning translation unit. Ninja's
compiler dependency files provide included-header freshness. Module-owned
Incbin resources are packaged by their BlitzMax source unit and linked into XIP
flash in the same way as application resources.

Pico module discovery uses the normal installed-module catalogue and is not
restricted to the `BRL` or `Pico` namespaces. Bundled namespaces and modules
installed by a user therefore follow the same target-specific interface,
source, native-input, and initialization pipeline. A wildcard header import
such as `Import "src/*.h"` contributes `src` as a native include directory; it
does not expand the matching headers into build inputs.

## Pico runtime and deployment

Pico tooling is resolved in this order: a `custom.bmk` option, the corresponding
environment variable, the host `PATH` where applicable, and finally the newest
matching tool in the Raspberry Pi managed installation under `.pico-sdk` in the
user's home directory. This works on macOS, Linux, and Windows; the managed
CMake lookup understands both the macOS application bundle and ordinary
`bin/cmake` layouts.

The available `custom.bmk` keys and their existing environment equivalents are:

| `custom.bmk` key | Environment variable |
| --- | --- |
| `pico.sdk` | `PICO_SDK_PATH` |
| `pico.toolchain` | `PICO_TOOLCHAIN_PATH` |
| `pico.cmake` | `PICO_CMAKE` |
| `pico.ninja` | `PICO_NINJA` |
| `pico.picotool` | `PICOTOOL_DIR` |
| `pico.pioasm` | `PICO_PIOASM_DIR` |
| `pico.board.header.dirs` | `PICO_BOARD_HEADER_DIRS` |
| `pico.board.cmake.dirs` | `PICO_BOARD_CMAKE_DIRS` |
| `pico.float.abi` | `PICO_FLOAT_ABI` |

For example, `#addoption pico.sdk "/opt/pico-sdk"` selects a non-default SDK.
Executable options may name either the executable or its containing directory.
The SDK and toolchain options name their respective roots.

`-board` accepts any board definition available to the selected Pico SDK. When
the named definition can be found, `bmk` infers the `pico` target and its
currently supported `arm` architecture, so `-l pico -g arm` may be omitted. The
board definition selects its RP2040 or ARM RP2350 platform, flash configuration,
default pins, and other board-level settings. Custom board definitions can be
made available through `pico.board.header.dirs` and
`pico.board.cmake.dirs` (or their Pico SDK environment equivalents).

`-float-abi auto` is the default: RP2040 uses the software floating-point ABI,
while ARM RP2350 uses the softfp ABI and its hardware FPU. `-float-abi hard`
selects the hard-float calling convention and is supported only by ARM RP2350
boards. The same setting can be supplied as `pico.float.abi` or
`PICO_FLOAT_ABI`.

`-gc-multicore` enables the experimental two-context GC handshake on Pico and
ESP32. bmk passes the matching option to the compiler and the target build,
and keeps its generated interfaces and build directory separate from the
default single-core mode. Managed workers in this stage may hold precise roots,
read heap objects, and poll. Allocation and heap mutation remain restricted to
the owner context. Omit the option for the existing single-core performance mode.

Pico applications use a platform-aware managed heap by default: `-heap auto`
selects 192 KiB for RP2040 boards and 384 KiB for ARM RP2350 boards. External
PSRAM is not included automatically. `-heap` accepts an explicit byte count or
a `k`, `KiB`, `m`, or `MiB` suffix. The selected arena is a compile definition
owned by the Pico CMake target, so it is included in linker capacity checks.
After linking, bmk reports the board's configured flash capacity, the managed
arena actually retained by the image, application/SDK RAM, the C heap reserve,
and remaining internal-RAM headroom.

For ESP32 profiles with `-heap-region psram`, `-heap auto` keeps one eighth of
the declared PSRAM capacity available to ESP-IDF and native services, with a
minimum reserve of 256 KiB. The remaining PSRAM is used for the BlitzMax
managed arena.

For Pico, `makeapp -x` means build, upload, verify, and start. bmk invokes the
installed picotool with automatic USB reset enabled. If the running firmware
does not expose a compatible reset interface, connect the Pico's own USB port
while holding BOOTSEL and rerun the same command. This workflow does not need a
debug probe. The generated UF2 can still be copied to the BOOTSEL volume
manually.

`makeapp -d -l pico` selects the normal BlitzMax debug configuration for a
Pico application. bcc2 enables `?debug` source blocks and emits GDB line
information referring to the original `.bmx` files, while omitting the desktop
console-debugger instrumentation. The Pico SDK builds the native image with
debug information and `PICO_DEOPTIMIZED_DEBUG=1`, retaining source parameters
and locals at `-O0`. `-r` remains the optimised deployment configuration.

`DebugStop` is emitted as a stable native marker. It is a no-op when firmware
runs without a debugger; the Pico GDB helper installs a hardware breakpoint on
that marker, with its BlitzMax caller directly beneath it in the call stack.
Probe launching is still a
separate OpenOCD/GDB step; `-x` currently retains its documented picotool
upload behaviour for both build modes.

## Embedded device inspection

`bmk boardinfo -l esp32 -board <profile>` reports the static information bmk
uses for a board: its ESP-IDF target and architecture, build settings, default
buses, onboard resources, pin constraints, and named GPIO map. The supplied
profiles live under `esp32.mod/boards`, one directory per board. Additional
profile roots can be supplied through `esp32.board.dirs` in `custom.bmk` or
`ESP32_BOARD_DIRS`, so a local or vendor profile does not require changing bmk.

A MicroSD resource can select `sdmmc_4bit` with four data pins and an
optional `frequency` in Hz. A `resource.microsd_power` may describe a
switch GPIO and active level, and an on-chip LDO channel where needed.
bmk exports these settings to the board header for the storage adapter.
One-bit profiles remain compatible.

Board profiles with an ESP-Hosted wireless companion describe the companion
target, supported features, SDIO transport, slot, clock, GPIOs and enable
polarity. bmk includes hosted dependencies only if the application imports
Wi-Fi or BLE supported by that profile.
A profile may choose an alternate MicroSD slot and interface for simultaneous
hosted wireless and SD access. The ordinary SD configuration is unchanged
for applications without hosted wireless.

An explicit recognised board is sufficient for normal embedded builds. For
example, `bmk makeapp -board baguette_s3 app.bmx` infers both `-l esp32` and
`-g xtensa`. If a name exists in both catalogues, `bmk` asks for `-l pico` or
`-l esp32`; if it exists in neither, an explicit platform supplies the missing
context for a custom Pico definition while ESP32 continues to require a loaded
profile.

`bmk deviceinfo -l esp32` uses the installed ESP-IDF `esptool` to report facts
read from one connected ESP32 device, including its chip, revision, features,
flash capacity and interface, crystal, USB mode, and MAC address. Set `ESPPORT`
or `esp32.port` when more than one serial device is available. The operation
does not erase or program flash and restarts the installed application after
inspection.

ESP32 tooling supports both Espressif's installer-managed layout and a manual
checkout stored independently from its downloaded tools. `IDF_PATH` identifies
the checkout, `IDF_TOOLS_PATH` identifies the tools root, and
`IDF_PYTHON_ENV_PATH` identifies the matching Python virtual environment. If
the latter two are unset, bmk checks the standard `.espressif` manual-install
layout and the installer-managed layout, using ESP-IDF's version metadata to
select a compatible Python environment.

The equivalent persistent `custom.bmk` options are `esp32.idf`, `esp32.tools`,
and `esp32.python`. A configured Python value may name either its virtual
environment directory or the Python executable itself. Configuration options
take precedence over their corresponding environment variables.

The ESP32 runtime also accepts persistent build defaults in `custom.bmk`:

```text
addoption esp32.target "baguette_s3"
addoption esp32.port "/dev/cu.usbmodem101"
addoption esp32.board.dirs "/path/to/custom/board/profiles"
addoption esp32.heap.region "psram"
addoption esp32.stack "16k"
```

`esp32.stack` sets the ESP-IDF main-task stack used to run the BlitzMax
application. It defaults to `16k`, accepts byte counts or `k`/`m` size suffixes,
must be at least 4 KiB, and cannot be `auto`. bmk rounds the requested size up
to the next 16-byte boundary. A source-directory `pre.bmk` can override the
machine-wide default for applications in that directory; use
`<output-name>.pre.bmk` to limit it to one application output. In either file,
write `setoption esp32.stack 32k`.

For Zigbee applications, `esp32.zigbee.stack` selects `zczr` for coordinator or
router roles and `zed` for end devices. The H2 defaults to `zczr` and the C6
to `zed`. Set a global default with `addoption esp32.zigbee.stack "zczr"` in
`custom.bmk`, or use `setoption esp32.zigbee.stack zed` in a source-directory
`pre.bmk` or an `<output-name>.pre.bmk` for one application. The optional
`esp32.zigbee.partitions` key selects a custom Zigbee partition table; relative
paths are resolved from the application's source directory. Both keys take
precedence over their `BMX_ESP32_ZIGBEE_*` environment equivalents.

For nRF52, `bmk` builds against Zephyr 4.5.0 and Zephyr SDK 1.0.1. Board
profiles in `mod/nrf52.mod/boards` select the Zephyr target, UF2 ID, and pin
overlay for the Tenstar ProMicro or Seeed XIAO nRF52840 variants. Set `nrf52.zephyr` to the
Zephyr checkout and `nrf52.sdk` to the Zephyr SDK root in `bin/custom.bmk`.
Their environment equivalents are `ZEPHYR_BASE` and
`ZEPHYR_SDK_INSTALL_DIR`. If the Zephyr workspace contains a sibling `.venv`
directory, `bmk` uses its `west` and Python dependencies automatically.
Otherwise set `nrf52.venv` (`NRF52_VENV`) to the virtual environment root or
`nrf52.west` (`WEST`) to the west executable or its containing directory.
Set `nrf52.overlay` (`BMX_NRF52_EXTRA_OVERLAY_FILE`) to an additional
devicetree overlay when a build needs a different board pin route; it is
applied after the nRF52 module's built-in overlay.
If a board's `INFO_UF2.TXT` reports a different `Board-ID`, set
`nrf52.uf2.boardid` (`NRF52_UF2_BOARD_ID`) to that exact value for upload.
Configured options take precedence over environment variables. The pinned
macOS, Linux, and Windows setup and UF2 instructions are in
`mod/nrf52.mod/README.md`.

For ESP32, `makeapp -x` also uses the selected board profile's console
transport. Profiles declaring native USB Serial/JTAG use esptool's USB reset
sequence; conventional UART profiles retain ESP-IDF's default DTR/RTS reset.
This keeps upload and restart board-driven rather than hardcoding individual
board names.

## ESP8266 runtime and deployment

ESP8266 is a separate target from ESP32. It uses Espressif's legacy ESP8266
RTOS SDK 3.4 and the `xtensa-lx106-elf` toolchain; an ESP-IDF installation for
ESP32 does not provide those components. The first supplied board profile is
`d1_mini_esp12f`, for generic ESP-12F D1 Mini boards with 4 MiB flash.

The board profile supplies the platform and architecture, so the shortest
normal build is:

```sh
bmk makeapp -r -board d1_mini_esp12f app.bmx
```

Add `-x` to upload and reset the board. The UART console runs at 74880 baud.
`-heap auto` currently reserves a conservative 12 KiB SRAM arena for managed
objects; an explicit `-heap` value may be between 1 KiB and 32 KiB.

Tool lookup checks persistent `custom.bmk` options, their environment
equivalents, then the standard ESP8266 layout beneath `~/.espressif`:

| `custom.bmk` key | Environment variable |
| --- | --- |
| `esp8266.idf` | `ESP8266_RTOS_SDK_PATH` |
| `esp8266.tools` | `ESP8266_TOOLS_PATH` |
| `esp8266.python` | `ESP8266_PYTHON` |
| `esp8266.toolchain` | `ESP8266_TOOLCHAIN_PATH` |
| `esp8266.port` | `ESP8266_PORT` |

`bmk deviceinfo -l esp8266` reads the attached chip, flash, and MAC without
erasing it. `bmk boardinfo -l esp8266 -board d1_mini_esp12f` reports the build
configuration and named pin map without requiring a connected board.

ESP32 applications which import `Embedded.Network.BLE` automatically enable
the ESP-IDF Bluetooth controller and NimBLE host through generated build
defaults. Applications which do not import BLE keep those components disabled.

`bmk deviceinfo -l pico` similarly uses the installed `picotool` to report the
RP-series chip, revision, physical flash capacity, and identifiers that the
device exposes. It can temporarily request BOOTSEL mode from compatible running
firmware and returns the device to application mode afterward.

The detected silicon does not identify a retail development board. If `-board`
is supplied, bmk displays it separately as selected build configuration; it
never infers a board profile from a matching chip and flash combination. On
ESP32, bmk warns when that profile's configured firmware flash size differs
from the capacity reported by the device. `deviceinfo` fails for non-embedded
targets.

Board selection remains explicit: `-board baguette_s3` selects build defaults,
while `deviceinfo` describes attached silicon and flash. bmk compares the two
when both are available, but deliberately does not guess a retail board from
chip characteristics shared by many products.

## Tests

The `tests` directory contains focused unit and integration runners. Most
integration scripts expect paths to an isolated BlitzMax SDK and the freshly
built bmk/bcc executables; run a script without arguments to see its required
environment and usage.
