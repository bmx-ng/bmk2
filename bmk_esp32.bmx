' Copyright (c) 2026 Bruce A Henderson and contributors
' SPDX-License-Identifier: Zlib

SuperStrict

Import "bmk_pico.bmx"
Import "bmk_esp32_heap.bmx"
Import "bmk_esp32_profiles.bmx"
Include "bmk_esp32_paths.bmx"

Global _esp32BoardProfiles:TEsp32BoardProfileRegistry

Function LoadEsp32BoardProfileRoot(registry:TEsp32BoardProfileRegistry, root:String, required:Int)
	If FileType(root) <> FILETYPE_DIR
		If required Then Throw "ESP32 board profile directory was not found: " + root
		Return
	End If
	For Local name:String = EachIn LoadDir(root)
		Local directory:String = root + "/" + name
		If FileType(directory) <> FILETYPE_DIR Or FileType(directory + "/board.ini") <> FILETYPE_FILE Then Continue
		registry.Add(LoadEsp32BoardProfile(directory, name), directory + "/board.ini")
	Next
End Function

Function Esp32BoardProfiles:TEsp32BoardProfileRegistry()
	If _esp32BoardProfiles Then Return _esp32BoardProfiles
	_esp32BoardProfiles = New TEsp32BoardProfileRegistry
	LoadEsp32BoardProfileRoot(_esp32BoardProfiles, BlitzMaxPath() + "/mod/esp32.mod/boards", True)
	Local configured:String = processor.Option("esp32.board.dirs", "").Trim()
	If Not configured.length Then configured = getenv_("ESP32_BOARD_DIRS").Trim()
	If configured.length
		Local separator:String = ":"
		If PicoHostPlatform() = "win32" Then separator = ";"
		For Local root:String = EachIn configured.Split(separator)
			root = root.Trim()
			If root.length Then LoadEsp32BoardProfileRoot(_esp32BoardProfiles, root, True)
		Next
	End If
	If _esp32BoardProfiles.profiles.IsEmpty() Then Throw "No ESP32 board profiles were found"
	Return _esp32BoardProfiles
End Function

Function Esp32IdfPath:String()
	Local configured:String = processor.Option("esp32.idf", "").Trim()
	If Not configured.length Then configured = getenv_("IDF_PATH").Trim()
	If configured.length Then
		If FileType(configured + "/tools/idf.py") = FILETYPE_FILE Then Return RealPath(configured)
		Throw "The configured ESP-IDF path does not contain tools/idf.py: " + configured
	End If

	Local installationsRoot:String = PicoUserHome(PicoHostPlatform()) + "/.espressif"
	Local selected:String
	For Local name:String = EachIn LoadDir(installationsRoot)
		If Not name.StartsWith("v") Then Continue
		Local candidate:String = installationsRoot + "/" + name + "/esp-idf"
		If FileType(candidate + "/tools/idf.py") <> FILETYPE_FILE Then Continue
		If Not selected.length Or name > StripDir(ExtractDir(selected)) Then selected = candidate
	Next
	If selected.length Then Return RealPath(selected)
	Throw "Unable to locate ESP-IDF. Set IDF_PATH or esp32.idf in custom.bmk."
End Function

Function Esp32ToolsRoot:String(idfPath:String)
	Local optionValue:String = processor.Option("esp32.tools", "").Trim()
	Local configured:String = PicoPreferredConfiguredValue(optionValue, getenv_("IDF_TOOLS_PATH"))
	If configured.length
		Local explicitRoot:String = Esp32ToolsRootCandidate(configured)
		If explicitRoot.length Then Return explicitRoot
		If optionValue.length Then Throw "The esp32.tools path does not contain an ESP-IDF tools directory: " + configured
		Throw "IDF_TOOLS_PATH does not contain an ESP-IDF tools directory: " + configured
	End If
	Local root:String = Esp32ResolveToolsRoot("", PicoUserHome(PicoHostPlatform()), idfPath)
	If root.length Then Return root
	Throw "Unable to locate the ESP-IDF tools root. Set IDF_TOOLS_PATH; its default is the .espressif directory in the user's home."
End Function

Function Esp32Python:String(idfPath:String, toolsRoot:String)
	Local optionValue:String = processor.Option("esp32.python", "").Trim()
	Local configured:String = PicoPreferredConfiguredValue(optionValue, getenv_("IDF_PYTHON_ENV_PATH"))
	If configured.length
		Local explicitPython:String = Esp32PythonExecutable(configured, PicoHostPlatform())
		If explicitPython.length Then Return explicitPython
		If optionValue.length Then Throw "The esp32.python path does not contain a Python executable: " + configured
		Throw "IDF_PYTHON_ENV_PATH does not contain a Python executable: " + configured
	End If
	Local version:String = Esp32IdfVersion(idfPath)
	If Not version.length Then Throw "Unable to determine the ESP-IDF version from " + idfPath + "/tools/cmake/version.cmake"
	Local python:String = Esp32ResolvePython("", toolsRoot, idfPath, PicoHostPlatform())
	If python.length Then Return python
	Throw "Unable to locate the ESP-IDF " + Esp32IdfMajorMinor(version) + " Python environment under " + toolsRoot + "/python_env or " + toolsRoot + "/python"
End Function

Function Esp32BoardProfile:String()
	Local board:String
	If opt_target_board_set Then
		board = opt_target_board.Trim().ToLower()
	Else
		board = processor.Option("esp32.target", "esp32").Trim().ToLower()
	End If
	Local profile:TEsp32BoardProfile = Esp32BoardProfiles().Find(board)
	If profile Then Return profile.name
	Throw "Unsupported ESP32 board profile: " + board + ". Available profiles: " + Esp32BoardProfiles().Names() + "."
End Function

Function Esp32IdfTarget:String(boardProfile:String)
	Local profile:TEsp32BoardProfile = Esp32BoardProfiles().Find(boardProfile)
	If Not profile Then Throw "Unknown ESP32 board profile: " + boardProfile
	Return profile.idfTarget
End Function

Function Esp32TargetArchitecture:String(idfTarget:String)
	Select idfTarget.ToLower()
		Case "esp32", "esp32s2", "esp32s3"
			Return "xtensa"
		Case "esp32c2", "esp32c3", "esp32c5", "esp32c6", "esp32h2", "esp32p4", "esp32s31"
			Return "riscv32"
	End Select
	Throw "Unknown ESP-IDF target architecture: " + idfTarget
End Function

Function Esp32BoardMapValue:String(values:TMap, key:String)
	If Not values Then Return ""
	Return String(values.ValueForKey(key))
End Function

Function Esp32BoardUnsigned:Int(profile:TEsp32BoardProfile, section:String, values:TMap, key:String, required:Int = True)
	Local value:String = Esp32BoardMapValue(values, key)
	If Not value.length
		If required Then Throw "ESP32 board profile '" + profile.name + "' " + section + " has no " + key
		Return -1
	End If
	Local result:Int = Esp32ProfileUnsigned(value)
	If result < 0 Then Throw "ESP32 board profile '" + profile.name + "' " + section + " has invalid " + key + "='" + value + "'"
	Return result
End Function

Function Esp32ProfileByteSize:Long(value:String)
	Local normalized:String = value.Trim().ToLower()
	If Not normalized.length Or normalized = "none" Or normalized = "0" Then Return 0
	Local parsed:String = ParsePicoHeapSize(normalized)
	If parsed = "auto" Then Return 0
	Return Long(parsed)
End Function

Function GenerateEsp32BoardHeader:String(profile:TEsp32BoardProfile, buildDir:String, hostedEnabled:Int = False)
	Local includeDirectory:String = buildDir + "/board"
	CreateDir(includeDirectory, True)
	Local text:String = "#ifndef BLITZMAX_ESP32_BOARD_H~n#define BLITZMAX_ESP32_BOARD_H~n~n"
	text :+ "#define BMX_ESP32_BOARD_PROFILE ~q" + profile.name + "~q~n"
	Local i2c:TMap = profile.Bus("bus.i2c.default")
	If i2c
		text :+ "#define BMX_ESP32_BOARD_I2C_CONTROLLER " + Esp32BoardUnsigned(profile, "bus.i2c.default", i2c, "controller") + "~n"
		text :+ "#define BMX_ESP32_BOARD_I2C_SDA " + profile.PinNumber(Esp32BoardMapValue(i2c, "sda")) + "u~n"
		text :+ "#define BMX_ESP32_BOARD_I2C_SCL " + profile.PinNumber(Esp32BoardMapValue(i2c, "scl")) + "u~n"
	End If
	Local spi:TMap = profile.Bus("bus.spi.default")
	If spi
		text :+ "#define BMX_ESP32_BOARD_SPI_CONTROLLER " + Esp32BoardUnsigned(profile, "bus.spi.default", spi, "controller") + "~n"
		text :+ "#define BMX_ESP32_BOARD_SPI_MISO " + profile.PinNumber(Esp32BoardMapValue(spi, "miso")) + "u~n"
		text :+ "#define BMX_ESP32_BOARD_SPI_MOSI " + profile.PinNumber(Esp32BoardMapValue(spi, "mosi")) + "u~n"
		text :+ "#define BMX_ESP32_BOARD_SPI_CLOCK " + profile.PinNumber(Esp32BoardMapValue(spi, "clock")) + "u~n"
		Local chipSelect:String = Esp32BoardMapValue(spi, "chip_select")
		If chipSelect.length Then text :+ "#define BMX_ESP32_BOARD_SPI_CHIP_SELECT " + profile.PinNumber(chipSelect) + "u~n"
	End If
	Local microsd:TMap = TMap(profile.resources.ValueForKey("resource.microsd"))
	If microsd
		Local sdController:Int = Esp32BoardUnsigned(profile, "resource.microsd", microsd, "controller")
		Local sdInterface:String = Esp32BoardMapValue(microsd, "interface").ToLower()
		Local alternate:TMap = TMap(profile.resources.ValueForKey("resource.microsd_hosted"))
		If hostedEnabled And alternate
			sdController = Esp32BoardUnsigned(profile, "resource.microsd_hosted", alternate, "controller")
			sdInterface = Esp32BoardMapValue(alternate, "interface").ToLower()
			If sdInterface <> "sdmmc_1bit" And sdInterface <> "sdmmc_4bit" Then Throw "Invalid hosted MicroSD interface: " + sdInterface
		End If
		text :+ "#define BMX_ESP32_BOARD_SDMMC_CONTROLLER " + sdController + "~n"
		text :+ "#define BMX_ESP32_BOARD_SDMMC_CLOCK " + profile.PinNumber(Esp32BoardMapValue(microsd, "clock")) + "u~n"
		text :+ "#define BMX_ESP32_BOARD_SDMMC_COMMAND " + profile.PinNumber(Esp32BoardMapValue(microsd, "command")) + "u~n"
		text :+ "#define BMX_ESP32_BOARD_SDMMC_DATA0 " + profile.PinNumber(Esp32BoardMapValue(microsd, "data0")) + "u~n"
		For Local lane:Int = 1 To 3
			Local dataPin:String = Esp32BoardMapValue(microsd, "data" + lane)
			If dataPin.length Then text :+ "#define BMX_ESP32_BOARD_SDMMC_DATA" + lane + " " + profile.PinNumber(dataPin) + "u~n"
		Next
		If sdInterface = "sdmmc_4bit" Then
			For Local lane:Int = 1 To 3
				If Not Esp32BoardMapValue(microsd, "data" + lane).length Then Throw "4-bit SDMMC requires data" + lane
			Next
			text :+ "#define BMX_ESP32_BOARD_SDMMC_WIDTH 4~n"
		End If
		Local frequency:String = Esp32BoardMapValue(microsd, "frequency")
		If frequency.length Then
			Local freq:Int = Esp32BoardUnsigned(profile, "resource.microsd", microsd, "frequency")
			If freq < 400000 Or freq > 40000000 Or freq Mod 1000 Then Throw "SDMMC frequency must be a whole kHz between 400 kHz and 40 MHz"
			text :+ "#define BMX_ESP32_BOARD_SDMMC_FREQ_KHZ " + (freq / 1000) + "u~n"
		End If
		Local power:TMap = TMap(profile.resources.ValueForKey("resource.microsd_power"))
		If power
			If Esp32BoardMapValue(power, "type").ToLower() = "on_chip_ldo" Then
				text :+ "#define BMX_ESP32_BOARD_SDMMC_LDO " + Esp32BoardUnsigned(profile, "resource.microsd_power", power, "controller") + "u~n"
			End If
			Local powerPin:String = Esp32BoardMapValue(power, "pin")
			If powerPin.length Then
				Local active:String = Esp32BoardMapValue(power, "active").ToLower()
				If active <> "low" And active <> "high" Then Throw "MicroSD power pin requires active=low or active=high"
				text :+ "#define BMX_ESP32_BOARD_SDMMC_POWER_PIN " + profile.PinNumber(powerPin) + "u~n"
				text :+ "#define BMX_ESP32_BOARD_SDMMC_POWER_LEVEL " + Int(active = "high") + "~n"
			End If
		End If
	End If
	Local ethernet:TMap = TMap(profile.resources.ValueForKey("resource.ethernet"))
	If ethernet
		Local ethernetType:String = Esp32BoardMapValue(ethernet, "type").ToLower()
		Local ethernetInterface:String = Esp32BoardMapValue(ethernet, "interface").ToLower()
		text :+ "#define BMX_ESP32_BOARD_ETHERNET 1~n"
		If ethernetType.StartsWith("yt8531") Then text :+ "#define BMX_ESP32_BOARD_ETHERNET_PHY_YT8531 1~n"
		If ethernetInterface = "rgmii" Then text :+ "#define BMX_ESP32_BOARD_ETHERNET_INTERFACE_RGMII 1~n"
		If ethernetInterface = "rmii" Then text :+ "#define BMX_ESP32_BOARD_ETHERNET_INTERFACE_RMII 1~n"
		For Local key:String = EachIn ["mdc", "mdio", "reset", "interrupt", "tx_clock", "rx_clock", ..
				"phy_ref_clock", "tx_control", "rx_control", "txd0", "txd1", "txd2", "txd3", ..
				"rxd0", "rxd1", "rxd2", "rxd3"]
			Local pinName:String = Esp32BoardMapValue(ethernet, key)
			If pinName.length Then text :+ "#define BMX_ESP32_BOARD_ETHERNET_" + key.ToUpper() + " " + profile.PinNumber(pinName) + "~n"
		Next
	End If
	text :+ "~n#endif~n"
	Local path:String = includeDirectory + "/blitzmax_esp32_board.h"
	SaveText(text, path)
	Return includeDirectory
End Function

Function Esp32HostedResource:TMap(profile:TEsp32BoardProfile)
	Local companion:TMap = TMap(profile.resources.ValueForKey("resource.wireless_companion"))
	If Esp32BoardMapValue(companion, "driver").ToLower() = "esp_hosted" Then Return companion
	Return Null
End Function

Function Esp32HostedSdkconfig:String(profile:TEsp32BoardProfile)
	Const section:String = "resource.wireless_companion"
	Local companion:TMap = Esp32HostedResource(profile)
	If Not companion Then Throw "The active board profile has no ESP-Hosted companion"
	If Esp32BoardMapValue(companion, "interface").ToLower() <> "sdio" Then Throw "Only ESP-Hosted SDIO is implemented"
	Local target:String = Esp32BoardMapValue(companion, "target").ToLower()
	Select target
		Case "esp32", "esp32c5", "esp32c6", "esp32c61"
		Default
			Throw "Unsupported ESP-Hosted SDIO companion target '" + target + "'"
	End Select
	Local slot:Int = Esp32BoardUnsigned(profile, section, companion, "controller")
	If slot < 0 Or slot > 1 Then Throw "ESP-Hosted SDIO controller must be 0 or 1"
	Local frequency:Int = Esp32BoardUnsigned(profile, section, companion, "frequency")
	If frequency < 400000 Or frequency > 40000000 Or frequency Mod 1000 Then Throw "ESP-Hosted SDIO frequency must be a whole kHz between 400 kHz and 40 MHz"
	Local active:String = Esp32BoardMapValue(companion, "active").ToLower()
	If active <> "high" And active <> "low" Then Throw "ESP-Hosted companion enable polarity must be high or low"
	Local config:String = "CONFIG_ESP_HOSTED_ENABLED=y~nCONFIG_ESP_WIFI_REMOTE_ENABLED=y~nCONFIG_ESP_WIFI_REMOTE_LIBRARY_HOSTED=y~n"
	config :+ "CONFIG_ESP_HOSTED_CP_TARGET_" + target.ToUpper() + "=y~n"
	config :+ "CONFIG_ESP_HOSTED_SDIO_HOST_INTERFACE=y~nCONFIG_ESP_HOSTED_SDIO_SLOT_" + slot + "=y~n"
	config :+ "CONFIG_ESP_HOSTED_SDIO_4_BIT_BUS=y~nCONFIG_ESP_HOSTED_SDIO_CLOCK_FREQ_KHZ=" + (frequency / 1000) + "~n"
	config :+ "CONFIG_ESP_HOSTED_SDIO_RESET_ACTIVE_" + active.ToUpper() + "=y~n"
	Local keys:String[] = ["clock", "command", "data0", "data1", "data2", "data3", "reset"]
	Local symbols:String[] = ["CLK", "CMD", "D0", "D1_4BIT_BUS", "D2_4BIT_BUS", "D3_4BIT_BUS", "RESET"]
	For Local index:Int = 0 Until keys.length
		Local pin:Int = profile.PinNumber(Esp32BoardMapValue(companion, keys[index]))
		If pin < 0 Then Throw "ESP-Hosted SDIO requires a valid " + keys[index] + " pin"
		If index = 6 Then
			config :+ "CONFIG_ESP_HOSTED_SDIO_GPIO_RESET_SLAVE=" + pin + "~n"
		Else
			config :+ "CONFIG_ESP_HOSTED_PRIV_SDIO_PIN_" + symbols[index] + "_SLOT_" + slot + "=" + pin + "~n"
		End If
	Next
	' Leave optional host CLI, peer-data and unrelated features out of Wi-Fi builds.
	config :+ "CONFIG_ESP_HOSTED_CLI_ENABLED=n~nCONFIG_ESP_HOSTED_ENABLE_PEER_DATA_TRANSFER=n~n"
	Return config
End Function

Function GenerateEsp32SdkconfigDefaults:String(profile:TEsp32BoardProfile, buildDir:String, mainTaskStackSize:String, bleEnabled:Int = False, ethernetEnabled:Int = False, hostedEnabled:Int = False)
	Local source:String
	If profile.sdkconfigDefaults.length Then source = LoadText(profile.directory + "/" + profile.sdkconfigDefaults)
	' A BlitzMax call frame also carries precise-GC roots. ESP-IDF's 4 KiB
	' default is therefore too small for ordinary event/UI call chains.
	Local filtered:String
	For Local line:String = EachIn source.Replace("~r", "").Split("~n")
		If Not line.StartsWith("CONFIG_ESP_MAIN_TASK_STACK_SIZE=") Then filtered :+ line + "~n"
	Next
	source = filtered
	If source.length And Not source.EndsWith("~n") Then source :+ "~n"
	source :+ "CONFIG_ESP_MAIN_TASK_STACK_SIZE=" + mainTaskStackSize + "~n"
	If hostedEnabled Then source :+ Esp32HostedSdkconfig(profile)
	If bleEnabled
		If source.length And Not source.EndsWith("~n") Then source :+ "~n"
		source :+ "CONFIG_BT_ENABLED=y~n"
		If profile.idfTarget = "esp32"
			source :+ "CONFIG_BTDM_CTRL_MODE_BLE_ONLY=y~n"
			source :+ "CONFIG_BTDM_CTRL_MODE_BR_EDR_ONLY=n~n"
			source :+ "CONFIG_BTDM_CTRL_MODE_BTDM=n~n"
		End If
		source :+ "CONFIG_BT_BLUEDROID_ENABLED=n~n"
		source :+ "CONFIG_BT_NIMBLE_ENABLED=y~n"
		source :+ "CONFIG_BT_NIMBLE_NVS_PERSIST=y~n"
		If hostedEnabled Then source :+ "CONFIG_BT_CONTROLLER_DISABLED=y~nCONFIG_BT_NIMBLE_TRANSPORT_UART=n~nCONFIG_ESP_HOSTED_ENABLE_BT_NIMBLE=y~nCONFIG_ESP_HOSTED_NIMBLE_HCI_VHCI=y~n"
	End If
	If ethernetEnabled
		If source.length And Not source.EndsWith("~n") Then source :+ "~n"
		source :+ "CONFIG_ETH_USE_ESP32_EMAC=y~n"
	End If
	If profile.partitions.length
		Local partitionPath:String = RealPath(profile.directory + "/" + profile.partitions).Replace("\", "/")
		If source.length And Not source.EndsWith("~n") Then source :+ "~n"
		source :+ "CONFIG_PARTITION_TABLE_CUSTOM=y~n"
		source :+ "CONFIG_PARTITION_TABLE_CUSTOM_FILENAME=~q" + partitionPath + "~q~n"
	End If
	Local path:String = buildDir + "/sdkconfig.board.defaults"
	Local changed:Int = FileType(path) <> FILETYPE_FILE Or LoadText(path) <> source
	If Not SaveText(source, path) Then Throw "Unable to write ESP32 board sdkconfig defaults: " + path
	If changed And FileType(buildDir + "/sdkconfig") = FILETYPE_FILE Then
		If Not DeleteFile(buildDir + "/sdkconfig") Then Throw "Unable to refresh ESP32 sdkconfig"
	End If
	Return path
End Function

Function Esp32MainTaskStackSize:String()
	Local configured:String = processor.Option("esp32.stack", "16k").Trim()
	Local parsed:String = ParsePicoHeapSize(configured)
	If parsed = "auto" Then Throw "ESP32 main task stack size cannot be 'auto'"
	Local bytes:Long = Long(parsed)
	If bytes < 4096 Then Throw "ESP32 main task stack size must be at least 4 KiB"
	If bytes & 15 Then bytes = (bytes + 15) & ~15:Long
	Return String(bytes)
End Function

Function Esp32ToolchainBin:String(idfToolsPath:String, targetArchitecture:String, idfTarget:String)
	Local toolName:String
	Local compilerName:String
	Select targetArchitecture
		Case "xtensa"
			toolName = "xtensa-esp-elf"
			compilerName = "xtensa-" + idfTarget + "-elf-gcc"
		Case "riscv32"
			toolName = "riscv32-esp-elf"
			compilerName = "riscv32-esp-elf-gcc"
		Default
			Throw "Unsupported ESP32 toolchain architecture: " + targetArchitecture
	End Select
	Local toolRoot:String = Esp32ToolDirectory(idfToolsPath, toolName)
	If Not toolRoot.length Then Throw "Unable to locate the ESP-IDF " + targetArchitecture + " toolchain under " + idfToolsPath
	Local selected:String
	For Local version:String = EachIn LoadDir(toolRoot)
		Local candidate:String = toolRoot + "/" + version + "/" + toolName + "/bin"
		If FileType(candidate + "/" + compilerName) <> FILETYPE_FILE Then Continue
		If Not selected.length Or version > StripDir(ExtractDir(ExtractDir(selected))) Then selected = candidate
	Next
	If selected.length Then Return selected
	Throw "Unable to locate the ESP-IDF " + targetArchitecture + " compiler under " + toolRoot
End Function

Function Esp32SerialPort:String()
	Local configured:String = processor.Option("esp32.port", "").Trim()
	If Not configured.length Then configured = getenv_("ESPPORT").Trim()
	Return configured
End Function

Function MakeEsp32Application(mainSource:String, outputPath:String, compileOnly:Int)
	If compileOnly Then Throw "The ESP32 target currently produces complete ESP-IDF applications only"
	If processor.BCCVersion() <> "bcc2" Then Throw "The ESP32 target requires bcc2"
	Local boardProfile:String = Esp32BoardProfile()
	Local profile:TEsp32BoardProfile = Esp32BoardProfiles().Find(boardProfile)
	Local idfTarget:String = profile.idfTarget
	Local targetArchitecture:String = Esp32TargetArchitecture(idfTarget)
	If processor.CPU() <> targetArchitecture Then Throw "ESP-IDF target '" + idfTarget + "' requires the " + targetArchitecture + " architecture"

	Local arenaRegionOption:String = opt_pico_heap_region
	If Not opt_pico_heap_region_set Then arenaRegionOption = processor.Option("esp32.heap.region", "sram")
	Local arenaRegion:String = ParsePicoHeapRegion(arenaRegionOption)
	Local psramBytes:Long = Esp32ProfileByteSize(profile.psramSize)
	If arenaRegion = "psram" And psramBytes <= 0 Then
		Throw "ESP32 board profile '" + boardProfile + "' does not declare a fixed PSRAM capacity"
	End If
	Local arenaSize:String = ParsePicoHeapSize(opt_pico_heap)
	If arenaSize = "auto" Then
		If arenaRegion = "psram" Then
			Local automaticBytes:Long = Esp32AutomaticPSRAMHeapBytes(psramBytes)
			If automaticBytes < 1024 Then Throw "ESP32 PSRAM is too small for an automatic managed heap"
			arenaSize = String(automaticBytes)
		Else
			arenaSize = "65536"
		End If
	End If
	Local arenaBytes:Long = Long(arenaSize)
	If (arenaBytes & 15) Then arenaBytes = (arenaBytes + 15) & ~15:Long
	If arenaRegion = "psram" And arenaBytes > psramBytes Then
		Throw "ESP32 managed heap of " + arenaBytes + " bytes exceeds the profile PSRAM capacity of " + psramBytes + " bytes"
	End If
	arenaSize = String(arenaBytes)
	Local arenaInPSRAM:Int = arenaRegion = "psram"
	Local mainTaskStackSize:String = Esp32MainTaskStackSize()
	Local sdk:String = BlitzMaxPath()
	Local esp32ModuleRoot:String = sdk + "/mod/esp32.mod"
	Local blitzModuleRoot:String = sdk + "/mod/brl.mod/blitz.mod"
	Local bcc:String = EmbeddedBccExecutablePath(sdk, PicoHostPlatform())
	Local cmakeTemplate:String = esp32ModuleRoot + "/cmake/application"
	If FileType(esp32ModuleRoot) <> FILETYPE_DIR Then Throw "ESP32 modules were not found at " + esp32ModuleRoot
	If FileType(bcc) <> FILETYPE_FILE Then Throw "bcc2 was not found at " + bcc
	If FileType(cmakeTemplate + "/CMakeLists.txt") <> FILETYPE_FILE Then Throw "The ESP32 CMake application template is missing"

	Local idfPath:String = Esp32IdfPath()
	Local idfToolsRoot:String = Esp32ToolsRoot(idfPath)
	Local python:String = Esp32Python(idfPath, idfToolsRoot)
	Local pythonEnvironment:String = ExtractDir(ExtractDir(python))
	Local idfVersion:String = Esp32IdfVersion(idfPath)
	Local toolchainBin:String = Esp32ToolchainBin(idfToolsRoot, targetArchitecture, idfTarget)
	Local idfPy:String = idfPath + "/tools/idf.py"

	Local outputBase:String = outputPath
	Select ExtractExt(outputBase).ToLower()
		Case "elf", "bin"
			outputBase = StripExt(outputBase)
	End Select
	Local outputDirectory:String = ExtractDir(outputBase)
	If outputDirectory.length And FileType(outputDirectory) = FILETYPE_NONE Then CreateDir(outputDirectory, True)
	Local outputName:String = StripDir(outputBase)
	Local buildVariant:String = PicoBuildModeName()
	Local buildDir:String = ExtractDir(mainSource) + "/.bmx/" + StripDir(StripExt(mainSource)) + "." + buildVariant + ".esp32." + targetArchitecture + "." + boardProfile
	If opt_embedded_gc_multicore Then buildDir :+ ".gcmc"
	CreateDir(buildDir, True)
	Local compilerBuildRoot:String = buildDir + "/bcc"
	CreateDir(compilerBuildRoot, True)

	GeneratePicoInterface(bcc, sdk, "brl.blitz", blitzModuleRoot + "/blitz.bmx", blitzModuleRoot + "/blitz." + EmbeddedTargetMung() + ".i")

	Local applicationUnits:TList
	Local units:TList = DiscoverPicoModules(mainSource, applicationUnits)
	Local moduleInitializers:String = JoinPicoModuleField(units, "initialize")
	Local wifiEnabled:Int = moduleInitializers.Find("__bb_embedded_network_wifi_wifi") >= 0
	Local bleEnabled:Int = moduleInitializers.Find("__bb_embedded_network_ble_ble") >= 0
	Local companion:TMap = Esp32HostedResource(profile)
	Local hostedManagement:Int = moduleInitializers.Find("__bb_esp32_network_hosted_hosted") >= 0
	If hostedManagement And Not companion Then Throw "ESP32.Network.Hosted requires an ESP-Hosted wireless companion in the board profile"
	Local hostedEnabled:Int = companion And (wifiEnabled Or bleEnabled Or hostedManagement)
	If hostedEnabled
		Local available:String = "," + Esp32BoardMapValue(companion, "features").ToLower().Replace(" ", "") + ","
		If wifiEnabled And available.Find(",wifi,") < 0 Then Throw "The board's ESP-Hosted companion does not advertise Wi-Fi support"
		If bleEnabled And available.Find(",ble,") < 0 Then Throw "The board's ESP-Hosted companion does not advertise Bluetooth LE support"
	End If
	If hostedEnabled
		If moduleInitializers.Find("__bb_esp32_network_espnow_espnow") >= 0 Then Throw "ESP-NOW is not supported with the ESP-Hosted backend"
		Local microsd:TMap = TMap(profile.resources.ValueForKey("resource.microsd"))
		If microsd And moduleInitializers.Find("__bb_esp32_storage_sdcard_sdcard") >= 0 Then
			Local sdController:Int = Esp32BoardUnsigned(profile, "resource.microsd", microsd, "controller")
			Local alternate:TMap = TMap(profile.resources.ValueForKey("resource.microsd_hosted"))
			If alternate Then sdController = Esp32BoardUnsigned(profile, "resource.microsd_hosted", alternate, "controller")
			If sdController = Esp32BoardUnsigned(profile, "resource.wireless_companion", companion, "controller") Then
				Throw "ESP-Hosted and MicroSD select the same SDMMC slot. Configure a separate resource.microsd_hosted slot."
			End If
		End If
	End If
	Local boardInclude:String = GenerateEsp32BoardHeader(profile, buildDir, hostedEnabled)
	Local ethernetEnabled:Int = moduleInitializers.Find("__bb_embedded_network_ethernet_ethernet") >= 0
	Local zigbeeEnabled:Int = moduleInitializers.Find("__bb_esp32_network_zigbee_zigbee") >= 0
	Local nativeLinkOptions:TList
	Local nativeImports:TList = DiscoverPicoNativeImports(mainSource, units, nativeLinkOptions)
	Local generatedModuleSources:String[] = New String[0]
	Local specializationOwners:TMap = New TMap
	Local unitIndex:Int
	For Local unit:TPicoModuleUnit = EachIn units
		Local bundle:TPicoBuildBundle = GeneratePicoBuildBundle(bcc, sdk, unit.source, compilerBuildRoot + "/module_" + unitIndex, "module.c", unit.name, unit.sourceUnitPath, unit.interfacePath, "", False, "", PicoRuntimeHeaderPath(unit.source))
		AppendPicoBundleSources(bundle, generatedModuleSources, specializationOwners)
		unitIndex :+ 1
	Next

	Local generatedApplicationSources:String[] = New String[0]
	Local applicationIdentity:String = Bcc2ApplicationIdentity(mainSource)
	Local frameworkModule:String = ParseSourceFile(mainSource).framewk
	Local applicationUnitIndex:Int
	For Local applicationUnit:TPicoApplicationUnit = EachIn applicationUnits
		Local bundle:TPicoBuildBundle = GeneratePicoBuildBundle(bcc, sdk, applicationUnit.source, compilerBuildRoot + "/application_unit_" + applicationUnitIndex, "application_unit.c", applicationIdentity, applicationUnit.sourceUnitPath, applicationUnit.interfacePath, applicationIdentity, True, frameworkModule, PicoRuntimeHeaderPath(applicationUnit.source))
		AppendPicoBundleSources(bundle, generatedApplicationSources, specializationOwners)
		applicationUnitIndex :+ 1
	Next
	Local applicationBundle:TPicoBuildBundle = GeneratePicoBuildBundle(bcc, sdk, mainSource, compilerBuildRoot + "/application", "application.c", "", "", "", applicationIdentity, False, "", PicoRuntimeHeaderPath(mainSource))
	AppendPicoBundleSources(applicationBundle, generatedApplicationSources, specializationOwners)
	Local nativeCMake:String = GeneratePicoNativeCMake(nativeImports, nativeLinkOptions, buildDir)
	Local sdkconfigDefaults:String = GenerateEsp32SdkconfigDefaults(profile, buildDir, mainTaskStackSize, bleEnabled, ethernetEnabled, hostedEnabled)
	Local zigbeeStackMode:String = processor.Option("esp32.zigbee.stack", "").Trim().ToLower()
	If zigbeeEnabled And zigbeeStackMode.length And zigbeeStackMode <> "zczr" And zigbeeStackMode <> "zed" Then
		Throw "esp32.zigbee.stack must be zczr or zed"
	End If
	Local zigbeePartitions:String = processor.Option("esp32.zigbee.partitions", "").Trim()

	Local idfEnvironment:String = "PATH=" + CQuote(toolchainBin + PicoPathSeparator(PicoHostPlatform()) + getenv_("PATH")) + " IDF_PATH=" + CQuote(idfPath) + " IDF_TOOLS_PATH=" + CQuote(idfToolsRoot) + " IDF_PYTHON_ENV_PATH=" + CQuote(pythonEnvironment) + " ESP_IDF_VERSION=" + idfVersion + " IDF_VERSION=" + idfVersion + " "
	Local idfCommand:String = idfEnvironment + CQuote(python) + " " + CQuote(idfPy) + ..
		" -C " + CQuote(cmakeTemplate) + " -B " + CQuote(buildDir)
	Local command:String = idfCommand + ..
		" -DIDF_TARGET=" + idfTarget + ..
		" -DSDKCONFIG=" + CQuote(buildDir + "/sdkconfig") + ..
		" -DBLITZMAX_ESP32_SDK=" + CQuote(sdk) + ..
		" -DBLITZMAX_APPLICATION_ROOT=" + CQuote(ExtractDir(mainSource)) + ..
		" -DBLITZMAX_OUTPUT_NAME=" + outputName + ..
		" -DBLITZMAX_ESP32_ARENA_SIZE=" + arenaSize + ..
		" -DBLITZMAX_ESP32_ARENA_IN_PSRAM=" + arenaInPSRAM + ..
		" -DBLITZMAX_GENERATED_C=" + CQuote(JoinPicoPaths(generatedApplicationSources)) + ..
		" -DBLITZMAX_ESP32_GENERATED_SOURCES=" + CQuote(JoinPicoPaths(generatedModuleSources)) + ..
		" -DBLITZMAX_ESP32_NATIVE_CMAKE=" + CQuote(nativeCMake) + ..
		" -DBLITZMAX_ESP32_MODULE_INITIALIZERS=" + CQuote(moduleInitializers)
	If opt_embedded_gc_multicore Then command :+ " -DBLITZMAX_ESP32_GC_MULTICORE=ON"
	command :+ " -DBLITZMAX_ESP32_BOARD_INCLUDE=" + CQuote(boardInclude)
	command :+ " -DBLITZMAX_ESP32_HOSTED_ENABLED=" + hostedEnabled
	If sdkconfigDefaults.length Then command :+ " -DSDKCONFIG_DEFAULTS=" + CQuote(sdkconfigDefaults)
	' Always pass both values so removing a pre.bmk override clears CMake's cache.
	command :+ " -DBLITZMAX_ESP32_ZIGBEE_STACK_MODE=" + CQuote(zigbeeStackMode)
	command :+ " -DBLITZMAX_ESP32_ZIGBEE_PARTITIONS=" + CQuote(zigbeePartitions)
	command :+ " build"
	RunPicoCommand(command, "Building ESP-IDF application")

	Local builtBase:String = buildDir + "/" + outputName
	For Local extension:String = EachIn ["elf", "bin", "map"]
		If FileType(builtBase + "." + extension) = FILETYPE_FILE Then
			If Not CopyFile(builtBase + "." + extension, outputBase + "." + extension) Then Throw "Unable to publish ESP32 ." + extension + " output"
		End If
	Next
	If FileType(outputBase + ".elf") <> FILETYPE_FILE Then Throw "ESP-IDF did not produce " + outputName + ".elf"
	Print "ESP32 IDF target: " + idfTarget
	Print "ESP32 board profile: " + boardProfile
	Print "ESP32 managed heap: " + arenaSize + " bytes (" + arenaRegion.ToUpper() + ")"
	Print "ESP32 main task stack: " + mainTaskStackSize + " bytes"
	Print "ESP32 ELF: " + outputBase + ".elf"
	If FileType(outputBase + ".bin") = FILETYPE_FILE Then Print "ESP32 application image: " + outputBase + ".bin"
	If opt_execute Then
		Local serialPort:String = Esp32SerialPort()
		Local resetMode:String = profile.EsptoolResetMode()
		Local flashCommand:String
		If resetMode.length Then
			flashCommand = idfEnvironment + CQuote(python) + " -m esptool --chip " + idfTarget
			If serialPort.length Then flashCommand :+ " -p " + CQuote(serialPort)
			flashCommand :+ " --before " + resetMode + " --after hard-reset write-flash " + CQuote("@flash_args")
		Else
			flashCommand = idfCommand
			If serialPort.length Then flashCommand :+ " -p " + CQuote(serialPort)
			flashCommand :+ " flash"
		End If
		If serialPort.length Then
			Print "Uploading ESP32 firmware through " + serialPort
		Else
			Print "Uploading ESP32 firmware through the automatically detected serial port"
		End If
		If resetMode.length Then
			Local originalDirectory:String = CurrentDir()
			ChangeDir(buildDir)
			Try
				RunPicoCommand(flashCommand, "Uploading ESP32 firmware")
			Finally
				ChangeDir(originalDirectory)
			End Try
		Else
			RunPicoCommand(flashCommand, "Uploading ESP32 firmware")
		End If
		If profile.RequiresManualPostFlashReset()
			Print "ESP32 upload complete; press the board's RESET button to start the firmware."
		Else
			Print "ESP32 upload complete; firmware was started."
		End If
	End If
End Function
