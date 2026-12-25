SuperStrict

Import "bmk_config.bmx"
Import "bmk_ng.bmx"
Import "bmk_messages.generated.bmx"
Import "bmk_android_signing.bmx"
Import "bmk_macos_signing.bmx"
Import "bmk_ios.bmx"
Import BRL.PNGLoader
Import Text.XML
Import "file_util.c"
Import "hash.c"

'OS X Nasm doesn't work? Used to produce incorrect reloc offsets - haven't checked for a while 
Const USE_NASM:Int=False

Const IOS_HAS_MERGE:Int = False

Global androidReleaseSigningConfigured:Int

Const ANDROID_ICON_MIPMAP_ROOT:String = "/app/src/main/res/mipmap-"

Type TModOpt ' BaH
	Field cc_opts:String = ""
	Field ld_opts:TList = New TList
	Field cpp_opts:String = ""
	Field c_opts:String = ""
	Field asm_opts:String = ""
	
	Method addOption(qval:String, path:String)
		If qval.startswith("CC_OPTS") Then
			cc_opts:+ " " + setPath(ReQuote(qval[qval.find(":") + 1..].Trim()), path)
		ElseIf qval.startswith("CPP_OPTS") Then
			cpp_opts:+ " " + setPath(ReQuote(qval[qval.find(":") + 1..].Trim()), path)
		ElseIf qval.startswith("C_OPTS") Then
			c_opts:+ " " + setPath(ReQuote(qval[qval.find(":") + 1..].Trim()), path)
		ElseIf qval.startswith("ASM_OPTS") Then
			asm_opts:+ " " + setPath(ReQuote(qval[qval.find(":") + 1..].Trim()), path)
		ElseIf qval.startswith("LD_OPTS") Then
			Local opt:String = ReQuote(qval[qval.find(":") + 1..].Trim())
			
			If opt.startsWith("-L") Then
				opt = "-L" + CQuote(opt[2..])
			End If
			ld_opts.addLast opt
		ElseIf qval.startswith("CC_VOPT") Then
			setOption("cc_opts", qval)
		ElseIf qval.startswith("CPP_VOPT") Then
			setOption("cpp_opts", qval)
		ElseIf qval.startswith("C_VOPT") Then
			setOption("c_opts", qval)
		ElseIf qval.startswith("ASM_VOPT") Then
			setOption("asm_opts", qval)
		ElseIf qval.startswith("LD_VOPT") Then
			setOption("ld_opts", qval)
		End If
	End Method

	Function setOption(option:String, qval:String)
		Local opt:String = qval[qval.find(":") + 1..].Trim()
		Local parts:String[] = opt.Split("|")
		If parts.length = 2 Then
			globals.SetOption(option, parts[0].trim(), parts[1].Trim())
		End If
	End Function
	
	Method hasCCopt:Int(value:String)
		Return cc_opts.find(value) >= 0
	End Method

	Method hasCPPopt:Int(value:String)
		Return cpp_opts.find(value) >= 0
	End Method

	Method hasCopt:Int(value:String)
		Return c_opts.find(value) >= 0
	End Method

	Method hasASMopt:Int(value:String)
		Return asm_opts.find(value) >= 0
	End Method

	Method hasLDopt:Int(value:String)
		For Local opt:String = EachIn ld_opts
			If opt.find(value) >= 0 Then
				Return True
			End If
		Next
		Return False
	End Method

	Function setPath:String(value:String, path:String)
		If value.Contains("%PWD%") Then
			If FileType(path) = FILETYPE_FILE Then
				path = ExtractDir(path)
			End If
			Return value.Replace("%PWD%", path)
		End If
		
		' var replace
		Local s:Int = value.Find("%")
		If s >= 0 Then
			Local e:Int = value.Find("%", s + 1)
			If e >= 0 Then
				Local v:String = value[s+1..e]
				value = value[..s] + processor.option(v, "NA") + value[e+1..]
			End If
		End If
		
		Return value
	End Function
	
End Type

Global mod_opts:TModOpt ' BaH

Function Match:Int( ext$,pat$ )
	Return (";"+pat+";").Find( ";"+ext+";" )<>-1
End Function

Function HTTPEsc$( t$ )
	t=t.Replace( " ","%20" )
	Return t
End Function

Function Sys:Int( cmd$ )
	If opt_verbose
		Print cmd
	Else If opt_dumpbuild
		Local p$=cmd
		p=p.Replace( BlitzMaxPath()+"/","./" )
		WriteStdout p+"~n"
		Local t$="mkdir "
		If cmd.StartsWith( t ) And FileType( cmd[t.length..] ) Return 0
	EndIf
	Return system_( cmd )
End Function

Function Ranlib( dir$ )
	'
?MacOS
	If macos_version>=$1040 Return
?
	'
	For Local f$=EachIn LoadDir( dir )
		Local p$=dir+"/"+f
		Select FileType( p )
		Case FILETYPE_DIR
			Ranlib p
		Case FILETYPE_FILE
			If ExtractExt(f).ToLower()="a" Sys "ranlib "+p
		End Select
	Next
End Function

Function Assemble( src$,obj$ )
	processor.RunCommand("assemble", [src, obj])
End Function

Function AssembleNative( src$, obj$, opts:String )
	processor.RunCommand("assembleNative", [src, obj, opts])
End Function

Function Fasm2As( src$,obj$ )
	processor.RunCommand("fasm2as", [src, obj])
End Function

Function CompileC( src$,obj$,opts$ )
	processor.RunCommand("CompileC", [src, obj, opts])
End Function

Function CreateMergeArc( path$ , arc_path:String )
	Local cmd$
	Local outputPath:String = processor.TemporaryOutputPath(path)
	DeleteFile outputPath

	If processor.Platform() = "ios" Then
		Local proc:String = processor.CPU()
		Local opp:String
		Select proc
			Case "x86"
				proc = "i386"
				opp = "x86_64"
			Case "x64"
				proc = "x86_64"
				opp = "i386"
			Case "armv7"
				opp = "arm64"
			Case "arm64"
				opp = "armv7"
		End Select
		
		cmd = "lipo "

		If Not FileType(path) Then
			cmd :+ "-create -arch_blank " + opp + " -arch "
		Else
			cmd :+ CQuote(path)
			cmd :+ " -replace "
		End If
	
		cmd :+ proc + " " + CQuote(arc_path)
	
		cmd :+ " -output " + CQuote(outputPath)
	End If

	If cmd And processor.Sys(cmd)
		DeleteFile outputPath
		Throw TBmkMessages.ArchiveMergeFailed(path).Render()
	EndIf
	If cmd Then
		Local publicationError:String = processor.PublishOutput(outputPath, path)
		If publicationError Then
			DeleteFile outputPath
			Throw TBmkMessages.ArchiveMergedPublishFailed(path).Render() + "~n" + publicationError
		End If
	End If

End Function

Function LinkApp( path$,lnk_files:TList,makelib:Int,opts$ )
	Local inputs:TNativeInputs = New TNativeInputs
	Try
		LinkAppWithInputs(path, lnk_files, makelib, opts, inputs)
	Finally
		inputs.Cleanup()
	End Try
End Function

Function LinkAppWithInputs(path:String, lnk_files:TList, makelib:Int, opts:String, inputs:TNativeInputs)

	If processor.Platform() = "ios" Then

		PackageIOSApp(path, lnk_files, opts)

		Return
	End If

	Local publishedPath:String = path
	Local linkOutputPath:String = path
	Local atomicLink:Int = processor.Platform() = "macos" Or processor.Platform() = "osx" Or processor.Platform() = "win32" Or processor.Platform() = "linux" Or processor.Platform() = "raspberrypi" Or processor.Platform() = "haiku"
	If atomicLink Then
		linkOutputPath = processor.TemporaryOutputPath(path)
		DeleteFile linkOutputPath
	Else
		DeleteFile path
	End If

	Local cmd$
	Local files$
	Local tmpfile:String
	
	Local sb:TStringBuilder = New TStringBuilder(128)
	Local fb:TStringBuilder = New TStringBuilder(128)
	
	If opt_standalone Then
		tmpfile = String(globals.GetRawVar("EXEPATH")) + "/ld." + processor.AppDet() + ".txt.tmp"
	Else
		tmpfile = processor.TemporaryOutputPath(BlitzMaxPath() + "/tmp/ld.rsp")
	End If
	
	If processor.Platform() = "macos" Or processor.Platform() = "osx" Then
		sb.Append(processor.Option(processor.BuildName("gpp"), "g++"))

		Select processor.CPU()
			Case "ppc" 
				sb.Append(" -arch ppc" )
			Case "x86"
				sb.Append(" -arch i386 -read_only_relocs suppress")
			Case "x64"
				sb.Append(" -arch x86_64")
			Case "arm64"
				sb.Append(" -arch arm64")
		End Select
	
		If processor.Option(processor.BuildName("sysroot"), "") Then
			sb.Append(" -isysroot ").Append(processor.Option(processor.BuildName("sysroot"), ""))
		End If
	
		sb.Append(" -o ").Append(CQuote(linkOutputPath))
	
		If opt_debug Or opt_gdbdebug Then
			sb.Append(" -g")
		End If

		If processor.BCCVersion() = "BlitzMax" Then
			sb.Append(" ").Append(CQuote("-L" +CQuote( BlitzMaxPath()+"/lib" ) ))
		End If
	
		If Not opt_dumpbuild Then
			sb.Append(" -filelist ").Append(CQuote( tmpfile ))
		End If

		For Local t$=EachIn lnk_files
			If opt_dumpbuild Or (t[..1]="-") Or (t[..1]="`")
				sb.Append(" ").Append(t) 
			Else
				fb.Append(t).Append(Chr(10))
			EndIf
		Next
		sb.Append(" -lSystem -framework CoreServices -framework CoreFoundation")

		If opts Then
			sb.Append(" ").Append(opts)
		End If
		
		If processor.CPU() = "ppc"
			sb.Append(" -lc -lgcc_eh")
		End If
		
	End If
	
	If processor.Platform() = "win32"
		Local ext:String = ""
?win32
		ext = ".exe"
?
		Local version:Int = Int(processor.GCCVersion(True))
		Local usingLD:Int = False

		Local options:TStringBuilder = fb
		If processor.HasClang() Then
			options = sb
		End If

		' always use g++ instead of LD...
		' uncomment if we want to change to only use LD for GCC's < 4.x
		'If version < 40000 Then
		'	usingLD = True
		'End If
		' or we can override in the config...
		If globals.Get("link_with_ld") Or (version >= 40600 And version < 60000) Then
			usingLD = True
		End If
		
		Local blitzMaxLibDir:String = "/lib"
		If processor.CPU()="x64" Then
			blitzMaxLibDir = "/lib64"
		End If

		If usingLD Then
			sb.Append(CQuote(processor.Option("path_to_ld", processor.MinGWBinPath()+ "/ld" + ext))).Append(" -stack 4194304")

			If Not opt_debug And Not opt_gdbdebug Then
				sb.Append(processor.option("strip.debug", " -s "))
			End If

			If opt_apptype="gui" Then
				sb.Append(" -subsystem windows")
			End If
		Else
			Local prefix:String = processor.MinGWExePrefix()
			sb.Append(CQuote(processor.Option("path_to_gpp", processor.MinGWBinPath() + "/" + prefix + "g++" + ext)))

			If processor.HasClang() Then
				' LLVM's MinGW driver accepts the GNU linker spelling. This also
				' keeps cross-generated Windows bootstrap scripts from inheriting
				' the host Clang detection and silently losing their stack reserve.
				sb.Append(" -Wl,--stack,4194304")
			Else
				If version < 60000 Then
					sb.Append(" --stack=4194304")
				Else
					sb.Append(" -Wl,--stack,4194304")
				End If
			End If

			If Not opt_debug And Not opt_gdbdebug Then
				sb.Append(processor.option("strip.debug", " -s "))
			End If
			If opt_apptype="gui"
				If version < 60000 Then
					sb.Append(" --subsystem,windows -mwindows")
				Else
					sb.Append(" -Wl,--subsystem,windows -mwindows")
				End If
			Else
				If Not makelib
					sb.Append(" -mconsole")
				End If
			End If
			
			If opt_threaded Then
				If version < 60000 Then
					sb.Append(" -mthread")
				Else
					sb.Append(" -mthreads")
				End If
			End If
		End If
		If makelib Then
			sb.Append(" -shared")
			If processor.Platform() = "win32" Then
				sb.Append(" -static-libgcc")
			End If
		Else
			sb.Append(" -static")
			
			If opt_gprof Then
				sb.Append(" -pg")
			End If
		End If
		
		sb.Append(" -o ").Append(CQuote(linkOutputPath))
		If usingLD Then
			If processor.CPU()="x86"
				sb.Append(" ").Append(processor.MinGWLinkPaths()) ' the BlitzMax lib folder
				
				' linking for x86 when using mingw64 binaries
				If processor.HasTarget("x86_64") Then
					sb.Append(" -mi386pe")
				End If
			Else
				sb.Append(" ").Append(processor.MinGWLinkPaths()) ' the BlitzMax lib folder 
			End If

			If globals.Get("path_to_mingw_lib") Then
				sb.Append(" ").Append(CQuote( "-L"+CQuote( RealPath(processor.Option("path_to_mingw_lib", BlitzMaxPath()+"/lib") ) ) ))
			End If
			If globals.Get("path_to_mingw_lib2") Then
				sb.Append(" ").Append(CQuote( "-L"+CQuote( RealPath(processor.Option("path_to_mingw_lib2", BlitzMaxPath()+"/lib") ) ) ))
			End If
			If globals.Get("path_to_mingw_lib3") Then
				sb.Append(" ").Append(CQuote( "-L"+CQuote( RealPath(processor.Option("path_to_mingw_lib3", BlitzMaxPath()+"/lib") ) ) ))
			End If
		End If
	
		If makelib
			Local def$=StripExt(path)+".def"
			Local imp$=StripExt(path)+".a"

			If FileType( def )<>FILETYPE_FILE Then
				Print "Warning: Cannot locate .def file (" + def + "). Exporting ALL symbols."
			Else
				sb.Append(" ").Append(CQuote( def ))
			End If
			
			If version < 60000 Then
				sb.Append(" --out-implib ").Append(CQuote( imp ))
				If usingLD Then
					options.Append(" ").Append(CQuote( RealPath(processor.Option("path_to_mingw_lib", processor.MinGWDLLCrtPath()) + "/dllcrt2.o" ) ))
				End If
			Else
				sb.Append(" -Wl,--out-implib,").Append(CQuote( imp ))
			End If
		Else
			If usingLD
				fb.Append(" ").Append(CQuote( RealPath(processor.Option("path_to_mingw_lib2", processor.MinGWCrtPath()) + "/crtbegin.o" ) ))
				fb.Append(" ").Append(CQuote( RealPath(processor.Option("path_to_mingw_lib", processor.MinGWDLLCrtPath()) + "/crt2.o" ) ))
			End If
		EndIf
	
		Local xpmanifest$
		For Local filePath:String = EachIn lnk_files
			Local f:String = inputs.Prepare(filePath)
			Local t$=CQuote( f )
			If processor.HasClang() Then
				If f.StartsWith("-l") Then
					f = f.Replace(" ", "~n")
				End If
				t = f.Replace("\", "/").Replace(" ", "\ ").Replace("'", "\'")
			End If
			If opt_dumpbuild Or (t[..1]="-" And t[..2]<>"-l")
				sb.Append(" ").Append(t)
			Else
				If f.EndsWith( "/win32maxguiex.mod/xpmanifest.o" )
					xpmanifest=t
				Else
					If processor.HasClang() Then
						fb.Append("~n").Append(t)
					Else
						fb.Append(" ").Append(t)
					End If
				EndIf
			EndIf
		Next
		If xpmanifest Then
			If processor.HasClang() Then
				fb.Append("~n").Append(xpmanifest)
			Else
				fb.Append(" ").Append(xpmanifest)
			End If
		End If
		
		sb.Append(" ")
		If processor.HasClang() Then
			sb.Append("@")
		End If
		sb.Append(CQuote( tmpfile ))
	
		options.Append(" -lgdi32 -lwsock32 -lwinmm -ladvapi32")

		' add any user-defined linker options
		options.Append(" ").Append(opts)

		If usingLD
			If opts.Find("stdc++") = -1 Then
				options.Append(" -lstdc++")
			End If

			options.Append(" -lmingwex")
			
		
		' for a native Win32 runtiime of mingw 3.4.5, this needs to appear early.
		'If Not processor.Option("path_to_mingw", "") Then
		options.Append(" -lmingw32")
		'End If

			If opts.Find("gcc") = -1 Then
				options.Append(" -lgcc")
			End If

			' if using 4.8+ or mingw64, we need to link to pthreads
			If version >= 40800 Or processor.HasTarget("x86_64") Or processor.HasClang() Then
				options.Append(" -lwinpthread ")
				
				If processor.CPU()="x86" Then
					options.Append(" -lgcc")
				End If
			End If
			
			options.Append(" -lmoldname -lmsvcrt ")
		End If

		options.Append(" -luser32 -lkernel32 ")

		'If processor.Option("path_to_mingw", "") Then
			' for a non-native Win32 runtime, this needs to appear last.
			' (Actually, also for native gcc 4.x, but I dunno how we'll handle that yet!)
		If usingLD
			options.Append(" -lmingw32 ")
		End If

		' add any user-defined linker options, again - just to cover whether we missed dependencies before.
		options.Append(" ").Append(opts)

		'End If
		
		If Not makelib
			If usingLD
				options.Append(" ").Append(CQuote( processor.Option("path_to_mingw_lib2", processor.MinGWCrtPath()) + "/crtend.o" ))
			End If
		EndIf
		
		If Not processor.HasClang() Then
			fb.Insert(0,"INPUT(").Append(")")
		End If
	End If
	
	If processor.Platform() = "linux" Or processor.Platform() = "raspberrypi" Or processor.Platform() = "haiku"
		sb.Append(processor.Option(processor.BuildName("gpp"), "g++"))
		'cmd:+" -m32 -s -Os -pthread"
		If processor.Platform() <> "raspberrypi" And processor.Platform() <> "haiku" Then
			If processor.CPU() = "x86" Or processor.CPU() = "arm" Then
				sb.Append(" -m32")
			End If
			If processor.CPU() = "x64" Then
				sb.Append(" -m64")
			End If
		End If
		If opt_static Then
			sb.Append(" -static")
		End If
		If processor.Platform() <> "haiku" And Not opt_nopie Then
			sb.Append(" -no-pie -fpie")
		End If
		If opt_gprof Then
			sb.Append(" -pg")
		End If
		
		If processor.Platform() <> "haiku" Then
			sb.Append(" -pthread")
		Else
			sb.Append(" -lpthread")
		End If
		
		sb.Append(" -o ").Append(CQuote(linkOutputPath))
		sb.Append(" ").Append(CQuote( tmpfile ))
		
		If processor.Platform() <> "haiku" Then
			If processor.CPU() = "x86" Then
				sb.Append(" -L").Append(processor.Option(processor.BuildName("lib32"), "/usr/lib32"))
			End If
			sb.Append(" -L").Append(processor.Option(processor.BuildName("x11lib"), "/usr/X11R6/lib"))
			sb.Append(" -L").Append(processor.Option(processor.BuildName("lib"), "/usr/lib"))
		Else
			sb.Append(" -L").Append(CQuote( "/boot/system/develop/lib" ))
			sb.Append(" -L").Append(CQuote( BlitzMaxPath()+"/lib" ))
		End If
	
		For Local t$=EachIn lnk_files
			t=CQuote(t)
			If opt_dumpbuild Or (t[..1]="-" And t[..2]<>"-l") Or (t[..1]="`")
				sb.Append(" ").Append(t)
			Else
				fb.Append(" ").Append(t)
			EndIf
		Next
	
		fb.Insert(0,"INPUT(").Append(")")
	End If
	
	If processor.Platform() = "android" Then
		sb.Append(processor.Option(processor.BuildName("gpp"), "g++"))
		
		Local libso:String = StripDir(path)
		sb.Append(" -fPIC -shared -static-libstdc++ ")

		sb.Append(" -Wl,-soname,lib").Append(libso).Append(".so ")
		' SDLActivity locates SDL_main with dlsym, so retain it from appstub's archive.
		sb.Append(" -Wl,-u,SDL_main -Wl,--export-dynamic -rdynamic ")
		sb.Append(" -o ").Append(CQuote( ExtractDir(path) + "/lib" + libso + ".so" ))
		sb.Append(" ").Append(CQuote( tmpfile ))
		sb.Append(" ").Append(processor.Option("android.platform.sysroot", ""))
		
		For Local t$=EachIn lnk_files
			t=CQuote(t)
			If opt_dumpbuild Or (t[..1]="-" And t[..2]<>"-l")
				sb.Append(" ").Append(t)
			Else
				fb.Append(" ").Append(t)
			EndIf
		Next
	
		sb.Append(" -Wl,-Bdynamic -lGLESv2 -lGLESv1_CM ")
		sb.Append(" -llog -ldl -landroid ")
	
		fb.Insert(0,"INPUT(").Append(")")
	End If

	If processor.Platform() = "emscripten"
		sb.Append(processor.Option(processor.BuildName("gpp"), "em++"))

		' cmd:+" -pthread" ' No threading support yet...
		sb.Append(" -o ").Append(CQuote( path ))
		'cmd:+" -filelist "+CQuote( tmpfile )
		
		sb.Append(" ").Append(opts)
		
		For Local t$=EachIn lnk_files
			t=CQuote(t)
			'If opt_dumpbuild Or (t[..1]="-" And t[..2]<>"-l")
				sb.Append(" ").Append(t)
			'Else
			'	files:+" "+t
			'EndIf
		Next
	
		fb.Insert(0,"INPUT(").Append(")")
	End If
	
	If processor.Platform() = "nx" Then
		sb.Append(processor.Option(processor.BuildName("gpp"), "g++"))
		
		Local libso:String = StripDir(path)
		sb.Append(" -MMD -MP -MF ")
		sb.Append(" -march=armv8-a -mtune=cortex-a57 -mtp=soft -fPIE ")
		
		sb.Append(" -specs=").Append(processor.Option("nx.devkitpro", "")).Append("/libnx/switch.specs")
		sb.Append(" -g")
		'sb.Append(" -Wl,-Map,").Append(StripExt(path)).Append(".map")
		
		sb.Append(" -L").Append(NXLibDir())
	
		sb.Append(" -o ").Append(CQuote( path ))
		sb.Append(" ").Append(CQuote( tmpfile ))
		
		Local endLinks:TList = New TList
		
		For Local t$=EachIn lnk_files
			t=CQuote(t)
			If opt_dumpbuild Or (t[..1]="-" And t[..2]<>"-l") Or (t[..1]="`")
				sb.Append(" ").Append(t)
			Else
				If t.Contains("appstub") Or t.Contains("blitz.mod") Then
					endLinks.AddLast(t)
					Continue
				End If
				fb.Append(" ").Append(t)
			EndIf
		Next

		fb.Append(" -lnx -lm")
		For Local t:String = EachIn endLinks
			fb.Append(" ").Append(t)
		Next

		fb.Insert(0,"INPUT(").Append(")")
	End If

	Local t$=getenv_( "BMK_LD_OPTS" )
	If t 
		sb.Append(" ").Append(t)
	EndIf
	
	cmd = sb.ToString()
	files = fb.ToString()

	Local linkResult:Int
	Try
		If Not opt_standalone Then
			Local stream:TStream = WriteStream(tmpfile)
			If Not stream Then Throw TBmkMessages.LinkerResponseFileWriteFailed(tmpfile).Render()
			Try
				stream.WriteString(files)
			Finally
				stream.Close()
			End Try
		End If
		linkResult = processor.Sys(cmd)
	Finally
		If Not opt_standalone Then DeleteFile tmpfile
	End Try

	If linkResult Then
		If atomicLink Then DeleteFile linkOutputPath
		Throw TBmkMessages.LinkerLinkFailed(publishedPath).Render()
	End If
	If atomicLink Then
		TraceBuild("link output publish begin: " + publishedPath)
		Local publicationError:String = processor.PublishOutput(linkOutputPath, publishedPath)
		If publicationError Then
			DeleteFile linkOutputPath
			Throw TBmkMessages.LinkerOutputPublishFailed(publishedPath).Render() + "~n" + publicationError
		End If
	End If

	If opt_standalone
		Local stream:TStream=WriteStream( StripExt(tmpfile) )
		Local f:String = processor.FixPaths(files)
		' GCC response files treat backslash as an escape, even on Windows.
		' Keep batch commands native while spelling response-file paths portably.
		If processor.Platform() = "win32" Then f = f.Replace("\", "/")
		stream.WriteBytes f.ToCString(),f.length
		stream.Close
	End If
End Function

Function MergeApp(file1:String, file2:String, outputFile:String)

	If Not opt_quiet Print "[100%] Merging:"+StripDir(file1) + " + " + StripDir(file2) + " > " + StripDir(outputFile)

	Local cmd:String = "lipo -create ~q" + file1 + "~q ~q" + file2 + "~q -output ~q" + outputFile + "~q"
	
	If processor.Sys( cmd ) Throw TBmkMessages.ApplicationMergeFailed(file1, file2, outputFile).Render()
	
	DeleteFile file1
	DeleteFile file2

End Function

Function DeployAndroidProject()
	ConfigureAndroidReleaseSigning()

	Local appId:String = StripDir(StripExt(opt_outfile))
	If opt_debug And opt_outfile.EndsWith(".debug") Then
		appId :+ ".debug"
	End If

	Local buildDir:String = ExtractDir(opt_outfile)

	' eg. android-project-test_01
	Local projectDir:String = buildDir + "/android-project-" + appId '+ "-" + processor.CPU()
	Local resourceProject:String = BlitzMaxPath() + "/resources/android/android-project"
	If Not FileType(resourceProject) Then
		Throw TBmkMessages.AndroidResourcesMissing(resourceProject).Render()
	End If

	' A full build starts from the resource template again and removes stale files.
	' Normal builds refresh the managed configuration files below in place.
	If opt_all And FileType(projectDir) = FILETYPE_DIR Then
		If Not DeleteDir(projectDir, True) Then
			Throw TBmkMessages.CleanGeneratedDirectoryRemovalFailed(projectDir).Render()
		End If
	End If

	' check for dir
	If Not FileType(projectDir) Then
		' doesn't exist. create it
		If Not CopyDir(resourceProject, projectDir) Then Throw "Unable to create generated Android project: " + projectDir
	End If
	
	' check for valid dir
	If FileType(projectDir) <> FILETYPE_DIR Then
		Throw TBmkMessages.AndroidProjectDirectoryCreationFailed(projectDir).Render()
	End If

	' CopyDir does not preserve executable bits on every host/filesystem.
	' Keep the generated Unix Gradle wrapper directly runnable, and repair
	' projects produced by older bmk versions when they are reused.
?Not win32
	Local gradleWrapper:String = projectDir + "/gradlew"
	If FileType(gradleWrapper) = FILETYPE_FILE Then
		Local gradleMode:Int = FileMode(gradleWrapper)
		If gradleMode >= 0 Then SetFileMode gradleWrapper, gradleMode | %001001001
	End If
?

	' create assets dir if missing
	Local assetsDir:String = projectDir + "/app/src/main/assets"
	
	If FileType(assetsDir) <> FILETYPE_DIR Then
		CreateDir(assetsDir)

		If FileType(assetsDir) <> FILETYPE_DIR Then
			Throw TBmkMessages.AndroidAssetsDirectoryCreationFailed(assetsDir).Render()
		End If
	End If

	' create libs/abi dir if missing
	Local abiDir:String = projectDir + "/app/src/main/jniLibs"

	If FileType(abiDir) <> FILETYPE_DIR Then
		CreateDir(abiDir)

		If FileType(abiDir) <> FILETYPE_DIR Then
			Throw TBmkMessages.AndroidLibsDirectoryCreationFailed(abiDir).Render()
		End If
	End If
	
	abiDir :+ "/" + GetAndroidArch()

	If FileType(abiDir) <> FILETYPE_DIR Then
		CreateDir(abiDir)

		If FileType(abiDir) <> FILETYPE_DIR Then
			Throw TBmkMessages.AndroidAbiDirectoryCreationFailed(abiDir).Render()
		End If
	End If
	
	' Generated configuration files are refreshed on every build. Keep application
	' customizations in the .settings file and its declared overlays.
	If Not CopyFile(resourceProject + "/app/src/main/AndroidManifest.xml", projectDir + "/app/src/main/AndroidManifest.xml") Then Throw "Unable to refresh generated Android manifest"
	If Not CopyFile(resourceProject + "/app/src/main/res/values/strings.xml", projectDir + "/app/src/main/res/values/strings.xml") Then Throw "Unable to refresh generated Android strings"
	If Not CopyFile(resourceProject + "/app/src/main/res/values/styles.xml", projectDir + "/app/src/main/res/values/styles.xml") Then Throw "Unable to refresh generated Android styles"
	If Not CopyFile(resourceProject + "/app/src/main/res/values/colors.xml", projectDir + "/app/src/main/res/values/colors.xml") Then Throw "Unable to refresh generated Android colors"
	CreateDir projectDir + "/app/src/main/res/values-v31", True
	If Not CopyFile(resourceProject + "/app/src/main/res/values-v31/styles.xml", projectDir + "/app/src/main/res/values-v31/styles.xml") Then Throw "Unable to refresh generated Android 12 styles"
	If Not CopyFile(resourceProject + "/app/build.gradle", projectDir + "/app/build.gradle") Then Throw "Unable to refresh generated Android Gradle configuration"

	Local projectSettings:TMap = ParseApplicationIniFile()
	Local androidCompileSDK:String = ApplicationPositiveInteger(projectSettings, "android.compile.sdk", processor.Option("android.sdk.target", "35"))
	Local androidTargetSDK:String = ApplicationPositiveInteger(projectSettings, "android.target.sdk", processor.Option("android.sdk.target", "35"))
	Local androidMinSDK:String = ApplicationPositiveInteger(projectSettings, "android.min.sdk", processor.Option("android.platform", "21"))
	If androidTargetSDK.ToInt() > androidCompileSDK.ToInt() Then Throw "android.target.sdk cannot be greater than android.compile.sdk"
	If androidMinSDK.ToInt() > androidTargetSDK.ToInt() Then Throw "android.min.sdk cannot be greater than android.target.sdk"
	If androidMinSDK.ToInt() < processor.Option("android.platform", "21").ToInt() Then Throw "android.min.sdk cannot be lower than the native android.platform"
	projectSettings.Insert("android.compile.sdk", androidCompileSDK)
	projectSettings.Insert("android.target.sdk", androidTargetSDK)
	projectSettings.Insert("android.min.sdk", androidMinSDK)
	projectSettings.Insert("app.version.code", ApplicationPositiveInteger(projectSettings, "app.version.code", "1"))
	projectSettings.Insert("android.theme.parent", "android:Theme.NoTitleBar")
	If ApplicationSettingBool(projectSettings, "app.fullscreen", True) Then projectSettings.Insert("android.theme.parent", "android:Theme.NoTitleBar.Fullscreen")
	projectSettings.Insert("app.launch.background", ApplicationColor(projectSettings, "app.launch.background", "#000000"))
	ConfigureAndroidApplicationIcon(projectDir, projectSettings)

	Local appPackage:String = AndroidApplicationId(projectSettings)
	projectSettings.Insert("app.package", appPackage)

	Local packagePath:String = projectDir + "/app/src/main/java/" + PathFromPackage(appPackage)
	
	' create the package
	If Not FileType(packagePath) Then
		CreateDir(packagePath, True)
	
		If FileType(packagePath) <> FILETYPE_DIR Then
			Throw TBmkMessages.AndroidPackageCreationFailed(packagePath).Render()
		End If
	End If
	
	' copy/create java
	Local gameClassFile:String = packagePath+ "/BlitzMaxApp.java"
	
	If Not FileType(gameClassFile) Then
		CopyFile(projectDir + "/BlitzMaxApp.java", gameClassFile)
		
		If Not FileType(gameClassFile) Then
			Throw TBmkMessages.AndroidClassFileCreationFailed(gameClassFile).Render()
		End If
	End If
	
	' merge project data
	'     update AndroidManifest.xml
	MergeFile(projectDir + "/app/src/main", "AndroidManifest.xml", projectSettings)
	Local manifestOverlay:String = String(projectSettings.ValueForKey("android.manifest")).Trim()
	If manifestOverlay Then MergeAndroidManifest(projectDir + "/app/src/main/AndroidManifest.xml", ApplicationResourcePath(manifestOverlay))
	
	'     update BlitzMaxApp.java
	MergeFile(packagePath, "BlitzMaxApp.java", projectSettings)
	
	Local javaApp:String = LoadString( gameClassFile )
	' set the package
	javaApp = ReplaceBlock( javaApp, "app.package","package " + appPackage + ";" )
	SaveString(javaApp, gameClassFile)

	'     update strings.xml
	MergeFile(projectDir + "/app/src/main/res/values", "strings.xml", projectSettings)
	MergeFile(projectDir + "/app/src/main/res/values", "styles.xml", projectSettings)
	MergeFile(projectDir + "/app/src/main/res/values", "colors.xml", projectSettings)
	MergeFile(projectDir + "/app/src/main/res/values-v31", "styles.xml", projectSettings)

	'     update Gradle application configuration
	MergeFile(projectDir + "/app", "build.gradle", projectSettings)

	Local androidResources:String = String(projectSettings.ValueForKey("android.resources")).Trim()
	If androidResources Then
		Local androidResourcesPath:String = ApplicationResourcePath(androidResources)
		If FileType(androidResourcesPath) <> FILETYPE_DIR Then Throw "Android resource overlay directory not found: " + androidResourcesPath
		If Not CopyDir(androidResourcesPath, projectDir + "/app/src/main/res") Then Throw "Unable to copy Android resource overlay: " + androidResourcesPath
	End If

	' copy resources to assets
	CopyAndroidResources(buildDir, assetsDir)
End Function

Function IsAbsoluteApplicationResourcePath:Int(path:String)
	If Not path.length Then Return False
	If path[0] = Asc("/") Or path[0] = Asc("\") Then Return True
	Return path.length > 1 And path[1] = Asc(":")
End Function

Function ApplicationResourcePath:String(path:String)
	If IsAbsoluteApplicationResourcePath(path) Then Return RealPath(path)
	Return RealPath(ExtractDir(RealPath(opt_infile)) + "/" + path)
End Function

Function ApplicationSettingBool:Int(projectSettings:TMap, key:String, defaultValue:Int)
	Local value:String = String(projectSettings.ValueForKey(key)).Trim().ToLower()
	If Not value Then Return defaultValue
	Select value
		Case "1", "true", "yes", "on"
			Return True
		Case "0", "false", "no", "off"
			Return False
	End Select
	Throw "Invalid boolean value for " + key + ": " + value
End Function

Function ApplicationHexDigit:Int(value:Int)
	If value >= Asc("0") And value <= Asc("9") Then Return value - Asc("0")
	If value >= Asc("a") And value <= Asc("f") Then Return value - Asc("a") + 10
	If value >= Asc("A") And value <= Asc("F") Then Return value - Asc("A") + 10
	Return -1
End Function

Function ApplicationColor:String(projectSettings:TMap, key:String, defaultValue:String)
	Local value:String = String(projectSettings.ValueForKey(key)).Trim()
	If Not value Then value = defaultValue
	If value.length <> 7 Or value[0] <> Asc("#") Then Throw key + " must use #RRGGBB format"
	For Local i:Int = 1 Until value.length
		If ApplicationHexDigit(value[i]) < 0 Then Throw key + " must use #RRGGBB format"
	Next
	Return value.ToUpper()
End Function

Function ApplicationPositiveInteger:String(projectSettings:TMap, key:String, fallback:String)
	Local value:String = String(projectSettings.ValueForKey(key)).Trim()
	If Not value Then value = fallback.Trim()
	If Not value Or value.ToInt() <= 0 Then Throw key + " must be a positive integer"
	For Local char:Int = EachIn value
		If char < Asc("0") Or char > Asc("9") Then Throw key + " must be a positive integer"
	Next
	Return value
End Function

Function MacOSPlistText:String(value:String)
	Return value.Replace("&", "&amp;").Replace("<", "&lt;").Replace(">", "&gt;").Replace("~q", "&quot;").Replace("'", "&apos;")
End Function

Function MacOSConfiguredValue:String(projectSettings:TMap, signingProperties:TMap, key:String, environmentKey:String = "")
	Local environmentValue:String
	If environmentKey Then environmentValue = getenv_(environmentKey)
	Return MacOSPreferredSigningValue(environmentValue, String(signingProperties.ValueForKey(key)), ..
		String(projectSettings.ValueForKey(key)), processor.Option(key, ""))
End Function

Function MacOSApplicationInfoPlist:String(projectSettings:TMap, appId:String)
	Local appName:String = String(projectSettings.ValueForKey("app.name")).Trim()
	If Not appName Then appName = appId
	Local bundleIdentifier:String = String(projectSettings.ValueForKey("macos.bundle.identifier")).Trim()
	If Not bundleIdentifier Then bundleIdentifier = String(projectSettings.ValueForKey("app.package")).Trim()
	If Not bundleIdentifier Then bundleIdentifier = processor.Option("company_identifier", "com.blitzmax") + "." + appId.ToLower()
	Local marketingVersion:String = String(projectSettings.ValueForKey("app.version.name")).Trim()
	If Not marketingVersion Then marketingVersion = "1.0.0"
	Local buildVersion:String = ApplicationPositiveInteger(projectSettings, "app.version.code", "1")
	Local deploymentTarget:String = processor.Option("macos.deployment.target", "")
	If Not deploymentTarget Then Throw "The macOS deployment target was not configured"

	Local plist:TStringBuilder = New TStringBuilder
	plist.Append("<?xml version=~q1.0~q encoding=~qUTF-8~q?>~n")
	plist.Append("<!DOCTYPE plist PUBLIC ~q-//Apple//DTD PLIST 1.0//EN~q ~qhttp://www.apple.com/DTDs/PropertyList-1.0.dtd~q>~n")
	plist.Append("<plist version=~q1.0~q>~n<dict>~n")
	plist.Append("~t<key>CFBundleExecutable</key>~n~t<string>").Append(MacOSPlistText(appId)).Append("</string>~n")
	plist.Append("~t<key>CFBundleIconFile</key>~n~t<string>AppIcon</string>~n")
	plist.Append("~t<key>CFBundlePackageType</key>~n~t<string>APPL</string>~n")
	plist.Append("~t<key>CFBundleIdentifier</key>~n~t<string>").Append(MacOSPlistText(bundleIdentifier)).Append("</string>~n")
	plist.Append("~t<key>CFBundleName</key>~n~t<string>").Append(MacOSPlistText(appName)).Append("</string>~n")
	plist.Append("~t<key>CFBundleDisplayName</key>~n~t<string>").Append(MacOSPlistText(appName)).Append("</string>~n")
	plist.Append("~t<key>CFBundleVersion</key>~n~t<string>").Append(MacOSPlistText(buildVersion)).Append("</string>~n")
	plist.Append("~t<key>CFBundleShortVersionString</key>~n~t<string>").Append(MacOSPlistText(marketingVersion)).Append("</string>~n")
	plist.Append("~t<key>CFBundleDevelopmentRegion</key>~n~t<string>en</string>~n")
	plist.Append("~t<key>LSMinimumSystemVersion</key>~n~t<string>").Append(MacOSPlistText(deploymentTarget)).Append("</string>~n")
	plist.Append("~t<key>NSPrincipalClass</key>~n~t<string>NSApplication</string>~n")
	If opt_hi Then plist.Append("~t<key>NSHighResolutionCapable</key>~n~t<true/>~n")
	If globals.Get("custom_plist") Then plist.Append("~t").Append(globals.Get("custom_plist")).Append("~n")
	plist.Append("</dict>~n</plist>~n")

	Local result:String = plist.ToString()
	Local overlay:String = String(projectSettings.ValueForKey("macos.info.plist")).Trim()
	If overlay Then result = MergePropertyList(result, ApplicationResourcePath(overlay))
	Return result
End Function

Function WriteMacOSApplicationIcon(exeDir:String, projectSettings:TMap)
	Local destination:String = exeDir + "/Contents/Resources/AppIcon.icns"
	Local configuredIcon:String = String(projectSettings.ValueForKey("macos.icon")).Trim()
	If Not configuredIcon Then
		Local output:TStream = WriteStream(destination)
		If Not output Then Throw TBmkMessages.ApplicationIconsCreationFailed().Render()
		Local input:TStream = ReadStream("incbin::macos.icns")
		CopyStream input, output
		input.Close
		output.Close
		Return
	End If

	Local iconPath:String = ApplicationResourcePath(configuredIcon)
	If FileType(iconPath) <> FILETYPE_FILE Then Throw "macOS application icon not found: " + iconPath
	If ExtractExt(iconPath).ToLower() <> "icns" Then Throw "macos.icon must name an .icns file: " + iconPath
	If Not CopyFile(iconPath, destination) Then Throw "Unable to copy macOS application icon: " + iconPath
End Function

Function ConfigureMacOSApplicationBundle(exeDir:String, appId:String)
	Local projectSettings:TMap = ParseApplicationIniFile()
	Local signingProperties:TMap = LoadApplicationSigningProperties(ApplicationSigningPropertiesPath())
	Local staleConfigStamp:String = exeDir + "/Contents/MacOS/" + appId + ".module-config"
	If FileType(staleConfigStamp) = FILETYPE_FILE And Not DeleteFile(staleConfigStamp) Then
		Throw "Unable to remove stale macOS application build stamp: " + staleConfigStamp
	End If
	Local plist:String = MacOSApplicationInfoPlist(projectSettings, appId)
	Local plistPath:String = exeDir + "/Contents/Info.plist"
	SaveString plist, plistPath
	If FileType(plistPath) <> FILETYPE_FILE Then Throw TBmkMessages.ApplicationInfoPlistCreationFailed().Render()
	WriteMacOSApplicationIcon(exeDir, projectSettings)

	Local embeddedProfile:String = exeDir + "/Contents/embedded.provisionprofile"
	Local profile:String = MacOSConfiguredValue(projectSettings, signingProperties, "macos.provisioning.profile", "MACOS_PROVISIONING_PROFILE")
	If profile Then
		profile = ApplicationResourcePath(profile)
		If FileType(profile) <> FILETYPE_FILE Then Throw "macOS provisioning profile not found: " + profile
		If Not CopyFile(profile, embeddedProfile) Then Throw "Unable to copy macOS provisioning profile: " + profile
	Else If FileType(embeddedProfile) = FILETYPE_FILE Then
		DeleteFile embeddedProfile
	End If
End Function

Function SignMacOSApplicationBundle(appPath:String)
	If Not appPath Then Return
	Local projectSettings:TMap = ParseApplicationIniFile()
	Local signingProperties:TMap = LoadApplicationSigningProperties(ApplicationSigningPropertiesPath())
	Local identity:String = MacOSConfiguredValue(projectSettings, signingProperties, "macos.signing.identity", "MACOS_SIGNING_IDENTITY")
	If Not identity Then
		Local signaturePath:String = appPath + "/Contents/_CodeSignature"
		If FileType(signaturePath) = FILETYPE_DIR Then
			If processor.Sys("codesign --remove-signature " + CQuote(appPath)) Then Throw "Unable to remove stale macOS application signature: " + appPath
			If FileType(signaturePath) = FILETYPE_DIR And Not DeleteDir(signaturePath, True) Then Throw "Unable to remove stale macOS application signature directory: " + signaturePath
		End If
		Return
	End If

	Local command:String = "codesign --force --sign " + CQuote(identity)
	If ApplicationSettingBool(projectSettings, "macos.hardened.runtime", False) Then command :+ " --options runtime"
	If ApplicationSettingBool(projectSettings, "macos.signing.timestamp", False) Then command :+ " --timestamp"
	Local entitlements:String = String(projectSettings.ValueForKey("macos.entitlements")).Trim()
	If entitlements Then
		entitlements = ApplicationResourcePath(entitlements)
		If FileType(entitlements) <> FILETYPE_FILE Then Throw "macOS entitlements file not found: " + entitlements
		command :+ " --entitlements " + CQuote(entitlements)
	End If
	command :+ " " + CQuote(appPath)
	If processor.Sys(command) Then Throw "Unable to sign macOS application: " + appPath
	If processor.Sys("codesign --verify --strict " + CQuote(appPath)) Then Throw "Unable to verify macOS application signature: " + appPath
End Function

Function ApplicationColorComponent:Int(color:String, offset:Int)
	Return ApplicationHexDigit(color[offset]) * 16 + ApplicationHexDigit(color[offset + 1])
End Function

Function IOSStoryboardColor:String(color:String)
	Local red:String = String.FromFloat(Float(ApplicationColorComponent(color, 1)) / 255.0)
	Local green:String = String.FromFloat(Float(ApplicationColorComponent(color, 3)) / 255.0)
	Local blue:String = String.FromFloat(Float(ApplicationColorComponent(color, 5)) / 255.0)
	Return "<color key=~qbackgroundColor~q red=~q" + red + "~q green=~q" + green + "~q blue=~q" + blue + "~q alpha=~q1~q colorSpace=~qcustom~q customColorSpace=~qsRGB~q/>"
End Function

Function IOSDeviceFamily:String(value:String)
	Select value.Trim().ToLower()
		Case "", "universal", "all"
			Return "1,2"
		Case "iphone", "phone"
			Return "1"
		Case "ipad", "tablet"
			Return "2"
	End Select
	Throw "Invalid ios.device.family '" + value + "'; expected iphone, ipad, or universal"
End Function

Function PlistRootDictionary:TxmlNode(doc:TxmlDoc, path:String)
	If Not doc Then Throw "Unable to parse property list: " + path
	Local root:TxmlNode = doc.getRootElement()
	While root And root.getName() <> "plist"
		root = root.nextSibling()
	Wend
	If Not root Or root.getName() <> "plist" Then Throw "Property list root must be <plist>: " + path
	Local dict:TxmlNode = root.findElement("dict", "", "", MXML_DESCEND)
	If Not dict Then Throw "Property list must contain a root <dict>: " + path
	Return dict
End Function

Function ValidatePlistDictionary(children:TObjectList, path:String)
	If children.Count() Mod 2 Then Throw "Property list dictionary has an unmatched key or value: " + path
	For Local i:Int = 0 Until children.Count() Step 2
		Local keyNode:TxmlNode = TxmlNode(children.ValueAtIndex(i))
		If Not keyNode Or keyNode.getName() <> "key" Then Throw "Property list dictionary entries must begin with <key>: " + path
	Next
End Function

Function MergePropertyList:String(baseText:String, overlayPath:String)
	If Not overlayPath Then Return baseText
	If FileType(overlayPath) <> FILETYPE_FILE Then Throw "Property list overlay not found: " + overlayPath

	Local baseDoc:TxmlDoc = TxmlDoc.readDoc(baseText)
	Local overlayDoc:TxmlDoc = TxmlDoc.parseFile(overlayPath)
	Local baseDict:TxmlNode = PlistRootDictionary(baseDoc, "generated Info.plist")
	Local overlayDict:TxmlNode = PlistRootDictionary(overlayDoc, overlayPath)
	Local baseChildren:TObjectList = baseDict.getChildren()
	Local overlayChildren:TObjectList = overlayDict.getChildren()
	ValidatePlistDictionary(baseChildren, "generated Info.plist")
	ValidatePlistDictionary(overlayChildren, overlayPath)

	Local overridden:TMap = New TMap
	For Local i:Int = 0 Until overlayChildren.Count() Step 2
		Local keyNode:TxmlNode = TxmlNode(overlayChildren.ValueAtIndex(i))
		If overridden.Contains(keyNode.getContent()) Then Throw "Duplicate property list key '" + keyNode.getContent() + "' in " + overlayPath
		overridden.Insert(keyNode.getContent(), keyNode.getContent())
	Next

	Local result:TStringBuilder = New TStringBuilder
	result.Append("<?xml version=~q1.0~q encoding=~qUTF-8~q?>~n")
	result.Append("<!DOCTYPE plist PUBLIC ~q-//Apple//DTD PLIST 1.0//EN~q ~qhttp://www.apple.com/DTDs/PropertyList-1.0.dtd~q>~n")
	result.Append("<plist version=~q1.0~q>~n<dict>~n")
	For Local i:Int = 0 Until baseChildren.Count() Step 2
		Local keyNode:TxmlNode = TxmlNode(baseChildren.ValueAtIndex(i))
		If overridden.Contains(keyNode.getContent()) Then Continue
		result.Append("~t").Append(keyNode.ToString()).Append("~n")
		result.Append("~t").Append(TxmlNode(baseChildren.ValueAtIndex(i + 1)).ToString()).Append("~n")
	Next
	For Local i:Int = 0 Until overlayChildren.Count() Step 2
		result.Append("~t").Append(TxmlNode(overlayChildren.ValueAtIndex(i)).ToString()).Append("~n")
		result.Append("~t").Append(TxmlNode(overlayChildren.ValueAtIndex(i + 1)).ToString()).Append("~n")
	Next
	result.Append("</dict>~n</plist>~n")
	Local merged:String = result.ToString()
	baseDoc.Free()
	overlayDoc.Free()
	Return merged
End Function

Function CopyXMLAttributes(source:TxmlNode, destination:TxmlNode)
	For Local attribute:TxmlAttribute = EachIn source.getAttributeList()
		destination.setAttribute(attribute.getName(), attribute.getValue())
	Next
End Function

Function CloneXMLNode:TxmlNode(source:TxmlNode, parent:TxmlNode)
	Local clone:TxmlNode = parent.addChild(source.getName())
	CopyXMLAttributes(source, clone)
	Local children:TObjectList = source.getChildren()
	If children.IsEmpty() Then
		Local content:String = source.getContent()
		If content Then clone.setContent(content)
	Else
		For Local child:TxmlNode = EachIn children
			CloneXMLNode(child, clone)
		Next
	End If
	Return clone
End Function

Function AndroidManifestIdentity:String(node:TxmlNode)
	Select node.getName()
		Case "application", "uses-sdk", "supports-screens", "compatible-screens", "queries"
			Return node.getName()
		Case "uses-permission", "uses-permission-sdk-23", "uses-feature", "permission", "permission-group", "permission-tree", "activity", "activity-alias", "service", "receiver", "provider", "meta-data", "uses-library", "uses-native-library"
			Return node.getAttribute("android:name")
	End Select
	Return ""
End Function

Function FindAndroidManifestChild:TxmlNode(parent:TxmlNode, source:TxmlNode)
	Local identity:String = AndroidManifestIdentity(source)
	If Not identity Then Return Null
	For Local child:TxmlNode = EachIn parent.getChildren()
		If child.getName() = source.getName() And AndroidManifestIdentity(child) = identity Then Return child
	Next
	Return Null
End Function

Function MergeAndroidManifestNode(target:TxmlNode, overlay:TxmlNode)
	CopyXMLAttributes(overlay, target)
	For Local overlayChild:TxmlNode = EachIn overlay.getChildren()
		Local targetChild:TxmlNode = FindAndroidManifestChild(target, overlayChild)
		If targetChild Then
			MergeAndroidManifestNode(targetChild, overlayChild)
		Else
			CloneXMLNode(overlayChild, target)
		End If
	Next
End Function

Function MergeAndroidManifest(basePath:String, overlayPath:String)
	If Not overlayPath Then Return
	If FileType(overlayPath) <> FILETYPE_FILE Then Throw "Android manifest overlay not found: " + overlayPath
	Local baseDoc:TxmlDoc = TxmlDoc.parseFile(basePath)
	Local overlayDoc:TxmlDoc = TxmlDoc.parseFile(overlayPath)
	If Not baseDoc Then Throw "Unable to parse generated Android manifest: " + basePath
	If Not overlayDoc Then Throw "Unable to parse Android manifest overlay: " + overlayPath
	Local baseRoot:TxmlNode = baseDoc.getRootElement()
	Local overlayRoot:TxmlNode = overlayDoc.getRootElement()
	If Not baseRoot Or baseRoot.getName() <> "manifest" Then Throw "Generated Android manifest root must be <manifest>"
	If Not overlayRoot Or overlayRoot.getName() <> "manifest" Then Throw "Android manifest overlay root must be <manifest>: " + overlayPath
	MergeAndroidManifestNode(baseRoot, overlayRoot)
	If Not baseDoc.saveFile(basePath, True, True) Then Throw "Unable to save merged Android manifest: " + basePath
	baseDoc.Free()
	overlayDoc.Free()
End Function

Function ConfigureAndroidApplicationIcon(projectDir:String, projectSettings:TMap)
	Local configuredIcon:String = String(projectSettings.ValueForKey("app.icon")).Trim()
	If Not configuredIcon.length Then Return

	Local iconPath:String = ApplicationResourcePath(configuredIcon)
	If FileType(iconPath) <> FILETYPE_FILE Then
		Throw "Android application icon not found: " + iconPath
	End If

	Local icon:TPixmap = LoadPixmapPNG(iconPath)
	If Not icon Then
		Throw "Unable to load Android application icon as PNG: " + iconPath
	End If
	If icon.width <> icon.height Then
		Throw "Android application icon must be square: " + iconPath
	End If

	Local densities:String[] = ["mdpi", "hdpi", "xhdpi", "xxhdpi", "xxxhdpi"]
	Local sizes:Int[] = [48, 72, 96, 144, 192]
	For Local i:Int = 0 Until densities.length
		Local destination:String = projectDir + ANDROID_ICON_MIPMAP_ROOT + densities[i] + "/ic_launcher.png"
		If Not SavePixmapPNG(ResizePixmap(icon, sizes[i], sizes[i]), destination) Then
			Throw "Unable to write Android application icon: " + destination
		End If
	Next
End Function

Function ApplicationSigningPropertiesPath:String()
	Local ids:String[] = [StripDir(StripExt(opt_outfile)), StripDir(StripExt(opt_infile))]
	Local sourceDir:String = ExtractDir(RealPath(opt_infile))

	For Local id:String = EachIn ids
		Local path:String = sourceDir + "/" + id + ".signing.properties"
		If FileType(path) = FILETYPE_FILE Then Return path
	Next

	Return ""
End Function

Function LoadApplicationSigningProperties:TMap(path:String)
	Local properties:TMap = New TMap
	If Not path.length Then Return properties

	Local file:TStream = ReadFile(path)
	If Not file Then Throw "Unable to read application signing properties: " + path

	While Not Eof(file)
		Local line:String = ReadLine(file).Trim()
		If Not line.length Or line.StartsWith("#") Then Continue
		Local separator:Int = line.Find("=")
		If separator <= 0 Then Continue
		properties.Insert(line[..separator].Trim(), line[separator + 1..].Trim())
	Wend

	file.Close()
	Return properties
End Function

Function AndroidSigningValue:String(optionKey:String, environmentKey:String, properties:TMap, propertyKey:String)
	Return AndroidPreferredSigningValue(..
		getenv_(environmentKey), ..
		String(properties.ValueForKey(propertyKey)), ..
		processor.Option(optionKey, ""))
End Function

Function ConfigureAndroidReleaseSigning()
	androidReleaseSigningConfigured = False
	putenv_ "BMX_ANDROID_SIGNING_STORE_FILE="
	putenv_ "BMX_ANDROID_SIGNING_STORE_PASSWORD="
	putenv_ "BMX_ANDROID_SIGNING_KEY_ALIAS="
	putenv_ "BMX_ANDROID_SIGNING_KEY_PASSWORD="

	If Not opt_release Then Return

	Local propertiesPath:String = ApplicationSigningPropertiesPath()
	Local properties:TMap = LoadApplicationSigningProperties(propertiesPath)
	Local storeFile:String = AndroidSigningValue("android.signing.keystore", "ANDROID_KEYSTORE_PATH", properties, "storeFile")
	Local storePassword:String = AndroidSigningValue("android.signing.store.password", "ANDROID_KEYSTORE_PASSWORD", properties, "storePassword")
	Local keyAlias:String = AndroidSigningValue("android.signing.key.alias", "ANDROID_KEY_ALIAS", properties, "keyAlias")
	Local keyPassword:String = AndroidSigningValue("android.signing.key.password", "ANDROID_KEY_PASSWORD", properties, "keyPassword")

	Local configured:Int = storeFile.length Or storePassword.length Or keyAlias.length Or keyPassword.length
	If Not configured Then
		Print "Android release signing is not configured; creating an unsigned APK."
		Return
	End If

	Local missing:String
	If Not storeFile.length Then missing :+ " storeFile"
	If Not storePassword.length Then missing :+ " storePassword"
	If Not keyAlias.length Then missing :+ " keyAlias"
	If Not keyPassword.length Then missing :+ " keyPassword"
	If missing.length Then Throw "Android release signing configuration is incomplete; missing:" + missing

	If propertiesPath.length Then
		Local relativeStoreFile:String = RealPath(ExtractDir(propertiesPath) + "/" + storeFile)
		If FileType(relativeStoreFile) = FILETYPE_FILE Then storeFile = relativeStoreFile
	End If
	storeFile = RealPath(storeFile)
	If FileType(storeFile) <> FILETYPE_FILE Then Throw "Android signing keystore not found: " + storeFile

	putenv_ "BMX_ANDROID_SIGNING_STORE_FILE=" + storeFile
	putenv_ "BMX_ANDROID_SIGNING_STORE_PASSWORD=" + storePassword
	putenv_ "BMX_ANDROID_SIGNING_KEY_ALIAS=" + keyAlias
	putenv_ "BMX_ANDROID_SIGNING_KEY_PASSWORD=" + keyPassword
	androidReleaseSigningConfigured = True
End Function

Function GetAndroidArch:String()
	Local arch:String
	Select processor.CPU()
		Case "x86"
			arch = "x86"
		Case "x64"
			arch = "x86_64"
		Case "arm"
			arch = "armeabi-v7a"
		Case "armeabi"
			arch = "armeabi"
		Case "armeabiv7a"
			arch = "armeabi-v7a"
		Case "arm64v8a"
			arch = "arm64-v8a"
		Default
			Throw TBmkMessages.AndroidArchitectureInvalid(processor.CPU()).Render()
	End Select
	Return arch
End Function

Function CopyAndroidResources(buildDir:String, assetsDir:String)

	Local paths:String[] = SplitPaths(String(globals.GetRawVar("resource_path")))
	
	If paths Then
		For Local dir:String = EachIn paths
			Local resourceDir:String = buildDir + "/" + dir
			
			If Not FileType(resourceDir) Then
				Print "Warning : Defined resource_path '" + dir + "' not found"
			End If
			
			If FileType(resourceDir) = FILETYPE_DIR Then
				
				CopyDir assetsDir + "/" + dir, resourceDir
				
			End If
				
		Next
	End If

End Function

Function GetAndroidSDKTarget:String()
	Local sdkPath:String = processor.Option("android.sdk", "") + "/platforms"
	Local target:String = processor.Option("android.sdk.target", "")
	
	Local targetPath:String
	
	If target Then
		targetPath = sdkPath + "/android-" + target
		
		If FileType(targetPath) = FILETYPE_DIR Then
			Return target
		End If
		
	End If
	
	' find highest numbered target platform dir
	Local dirs:String[] = LoadDir(sdkPath, True)
	Local high:Int
	
	For Local dir:String = EachIn dirs
	
		Local index:Int = dir.Find("android-")
		
		If index >= 0 Then
			Local value:Int = dir[index + 8..].ToInt()
			high = Max(value, high)
		End If
	
	Next
	
	If high > 0 Then
		Return high
	End If
	
End Function

Function NXLibDir:String()
	Return processor.Option("nx.devkitpro", "") + "/libnx/lib"
End Function

Function NxToolsDir:String()
	Return processor.Option("nx.devkitpro", "") + "/tools/bin"
End Function

Function BuildNxDependencies()
	
	BuildNxNso()
	BuildNxNacp()
	BuildNxNro()
	
End Function

Function BuildNxNso()

	If Not opt_quiet Print "Building:" + StripDir(StripExt(opt_outfile)) + ".nso"

	Local toolName:String = "elf2nso"
	Local elf2nso:String = NxToolsDir() + "/" + toolName
?win32
	elf2nso :+ ".exe"
?
	If Not FileType(elf2nso) Then
		Throw TBmkMessages.NxToolMissing(toolName, elf2nso).Render()
	End If

	Local app:String = StripExt(opt_outfile)
	
	Local cmd:String = elf2nso + " " + CQuote(app + ".elf")
	cmd :+ " " + CQuote(app + ".nso")
	
	Sys(cmd)
End Function

Function BuildNxNacp()

	If Not opt_quiet Print "Building:" + StripDir(StripExt(opt_outfile)) + ".nacp"

	Local toolName:String = "nacptool"
	Local nacptool:String = NxToolsDir() + "/" + toolName
?win32
	nacptool :+ ".exe"
?
	If Not FileType(nacptool) Then
		Throw TBmkMessages.NxToolMissing(toolName, nacptool).Render()
	End If

	Local app:String = StripExt(opt_outfile)
	
	Local cmd:String = nacptool + " --create"
	Local name:String = processor.AppSetting("app.name")
	If Not name Then
		name = StripDir(StripExt(opt_outfile))
	End If
	cmd :+ " " + CQuote(name)
	
	Local auth:String = processor.AppSetting("app.company")
	If Not auth Then
		auth = "Unspecified Author"
	End If
	cmd :+ " " + CQuote(auth)
	
	Local ver:String = processor.AppSetting("app.version.name")
	If Not ver Then
		ver = "1.0.0"
	End If
	cmd :+ " " + CQuote(ver)
	
	cmd :+ " " + CQuote(app + ".nacp")

	Sys(cmd)
End Function

Function BuildNxNro()

	If Not opt_quiet Print "Building:" + StripDir(StripExt(opt_outfile)) + ".nro"

	Local toolName:String = "elf2nro"
	Local elf2nro:String = NxToolsDir() + "/" + toolName
?win32
	elf2nro :+ ".exe"
?

	If Not FileType(elf2nro) Then
		Throw TBmkMessages.NxToolMissing(toolName, elf2nro).Render()
	End If

	' get icon
	Local icon:String
	' app.jpg
	' TODO
	' icon.jpg
	' TODO
	' default icon
	If Not icon Then
		icon = processor.Option("nx.devkitpro", "") + "/libnx/default_icon.jpg"
		If Not FileType(icon) Then
			Throw TBmkMessages.NxDefaultIconMissing(icon).Render()
		End If
	End If
	
	Local app:String = StripExt(opt_outfile)
	
	Local cmd:String = elf2nro + " " + CQuote(app + ".elf")
	cmd :+ " " + CQuote(app + ".nro")
	cmd :+ " --icon=" + CQuote(icon)
	cmd :+ " --nacp=" + CQuote(app + ".nacp")
	
	Local romfsDir:String = ExtractDir(opt_outfile) + "/romfs"
	
	If FileType(romfsDir) = FILETYPE_DIR Then
		cmd :+ " --romfsdir=" + CQuote(romfsDir)
	End If
	
	Sys(cmd)	
End Function

Function PathFromPackage:String(package:String)
	Return package.Replace(".", "/")
End Function

Function MergeFile(dir:String, file:String, settings:TMap)
	Local s:String = LoadString(dir + "/" + file)
	s = ReplaceEnv(s, settings)
	SaveString(s, dir + "/" + file)
End Function

Function ReplaceEnv:String( str:String, settings:TMap )
	Local bits:TStringStack = New TStringStack

	Repeat
		Local i:Int = str.Find( "${" )
		If i=-1 Exit

		Local e:Int = str.Find( "}",i+2 ) 
		If e=-1 Exit
		
		If i>=2 And str[i-2..i] = "//" Then
			bits.AddLast str[..e+1]
			str = str[e+1..]
			Continue
		EndIf
		
		Local t:String = str[i+2..e]

		Local v:String = String(settings.ValueForKey(t))

		If Not v Then
			v = "${" + t + "}"
		End If

		bits.AddLast str[..i]
		bits.AddLast v
		
		str = str[e+1..]
	Forever
	If bits.IsEmpty() Then
		Return str
	End If
	
	bits.AddLast str
	Return bits.Join( "" )
End Function

Function ReplaceBlock:String( Text:String,tag:String,repText:String,mark:String="~n//" )

	'find begin tag
	Local beginTag:String = mark+"${start."+tag+"}"
	Local i:Int = Text.Find( beginTag )
	If i=-1 Throw TBmkMessages.TargetProjectBlockBeginMissing(tag).Render()
	i :+ beginTag.Length
	While i < Text.Length And Text[i-1]<>10
		i :+ 1
	Wend
	
	'find end tag
	Local endTag:String = mark+"${end."+tag+"}"
	Local i2:Int = Text.Find( endTag,i-1 )
	If i2=-1 Throw TBmkMessages.TargetProjectBlockEndMissing(tag).Render()
	If Not repText Or repText[repText.Length-1]=10 Then
		i2 :+ 1
	End If
	
	Return Text[..i]+repText+Text[i2..]
End Function

Function SplitPaths:String[](paths:String)
	Local split:String[] = New String[0]
	
	Local inQuote:Int
	Local token:String
	For Local i:Int = 0 Until paths.length
		Local char:Int = paths[i]
		If char = Asc("~q") Then
			inQuote = Not inQuote
		Else If char = Asc(" ") And Not inQuote Then
			token = token.Trim()
			If token Then
				split :+ [token]
			End If
			token = Null
		Else
			token :+ Chr(char)
		End If
	Next
	
	token = token.Trim()
	If token Then
		split :+ [token]
	End If
	
	Return split
End Function

Function PackageIOSApp( path$, lnk_files:TList, opts$ )

	Local templatePath:String = BlitzMaxPath() + "/resources/ios/template"
	
	If Not FileType(templatePath) Then
		Throw TBmkMessages.IosTemplateDirectoryMissing(templatePath).Render()
	End If
	
	Local appId:String = StripDir(StripExt(opt_outfile))
	Local appPath:String = ExtractDir(opt_outfile)
	Local projectName:String = iOSFixAppId(appId)
	If Not projectName Then projectName = "BlitzMaxApp"
	Local projectSettings:TMap = ParseApplicationIniFile()

	Local appProjectDir:String = appPath + "/" + appId + ".xcodeproj"
	If Not FileType(appProjectDir) Then
		CopyDir templatePath + "/project.xcodeproj", appProjectDir
	End If


	Local projectPath:String = appProjectDir + "/project.pbxproj"
	If Not CopyFile(templatePath + "/project.xcodeproj/project.pbxproj", projectPath) Then
		Throw "Unable to refresh generated iOS project: " + projectPath
	End If
	
	Local uuid:String = "5CABB1EFACE"

	Local fileMap:TFileMap = New TFileMap
	
	For Local f:String = EachIn lnk_files
		Local kind:Int
		Select ExtractExt(f)
			Case "a"
				kind = TFileID.TYPE_ARC
			Case "o"
				kind = TFileID.TYPE_OBJ
			Case "dylib"
				kind = TFileID.TYPE_DYL
		Default
			If f.StartsWith("-l") Then
				kind = TFileID.TYPE_DYL
			End If
			If f.StartsWith("-framework") Then
				kind = TFileID.TYPE_FRM
			End If
		End Select
		fileMap.FileId(f, uuid, TFileMap.BUILD, kind)
	Next
	
	' add project-specific resource paths?
	Local paths:String[] = SplitPaths(String(globals.GetRawVar("resource_path")))
	If paths Then
		For Local f:String = EachIn paths
			fileMap.FileId(f, uuid, TFileMap.BUILD, TFileID.TYPE_DIR)
		Next
	End If

	Local project:String = LoadString(projectPath)

	' clean project
	project = iOSProjectClean(project, uuid)
	
	project = iOSProjectAppendFiles(project, uuid, fileMap)
	If Not project Then Throw "Unable to populate generated iOS Xcode project from template"

	Local appName:String = IOSApplicationName(projectSettings, appId)
	Local bundleIdentifier:String = IOSApplicationIdentifier(projectSettings, projectName)
	Local teamId:String = String(projectSettings.ValueForKey("ios.developer.team")).Trim()
	If Not teamId Then teamId = processor.Option("ios.developer.team", processor.Option("developer_team_id", ""))
	Local deploymentTarget:String = processor.Option("ios.deployment.target", "")
	If Not deploymentTarget Then Throw "The iOS deployment target was not configured"
	Local marketingVersion:String = String(projectSettings.ValueForKey("app.version.name")).Trim()
	If Not marketingVersion Then marketingVersion = "1.0.0"
	Local buildVersion:String = String(projectSettings.ValueForKey("app.version.code")).Trim()
	If Not buildVersion Then buildVersion = "1"
	Local entitlementsSetting:String
	Local configuredEntitlements:String = String(projectSettings.ValueForKey("ios.entitlements")).Trim()
	Local generatedEntitlementsName:String = projectName + ".entitlements"
	Local generatedEntitlementsPath:String = appPath + "/" + generatedEntitlementsName
	If configuredEntitlements Then
		Local entitlementsPath:String = ApplicationResourcePath(configuredEntitlements)
		If FileType(entitlementsPath) <> FILETYPE_FILE Then Throw "iOS entitlements file not found: " + entitlementsPath
		If RealPath(entitlementsPath) <> RealPath(generatedEntitlementsPath) Then
			If Not CopyFile(entitlementsPath, generatedEntitlementsPath) Then Throw "Unable to copy iOS entitlements: " + entitlementsPath
		End If
	End If
	If FileType(generatedEntitlementsPath) = FILETYPE_FILE Then
		entitlementsSetting = "CODE_SIGN_ENTITLEMENTS = ~q" + iOSProjectEscapedValue(generatedEntitlementsName) + "~q;"
	End If

	project = project.Replace("${PROJECT}", projectName)
	project = project.Replace("${APP_NAME}", iOSProjectEscapedValue(appName))
	project = project.Replace("${BUNDLE_IDENTIFIER}", bundleIdentifier)
	project = project.Replace("${TEAM_ID}", teamId)
	project = project.Replace("${DEPLOYMENT_TARGET}", deploymentTarget)
	project = project.Replace("${MARKETING_VERSION}", marketingVersion)
	project = project.Replace("${BUILD_VERSION}", buildVersion)
	project = project.Replace("${IOS_SDK}", processor.Option("ios.sdk", "iphoneos"))
	project = project.Replace("${IOS_ARCH}", IOSArchitecture(opt_arch))
	project = project.Replace("${IOS_DEVICE_FAMILY}", IOSDeviceFamily(String(projectSettings.ValueForKey("ios.device.family"))))
	project = project.Replace("${IOS_ENTITLEMENTS_SETTING}", entitlementsSetting)

	SaveString(project, projectPath)

	iOSCopyDefaultFiles(templatePath, appPath, projectSettings)

End Function

Function IOSApplicationName:String(projectSettings:TMap, appId:String)
	Local appName:String = String(projectSettings.ValueForKey("app.name")).Trim()
	If Not appName Then appName = appId
	Return appName
End Function

Function IOSApplicationIdentifier:String(projectSettings:TMap, projectName:String)
	Local bundleIdentifier:String = String(projectSettings.ValueForKey("ios.bundle.identifier")).Trim()
	If Not bundleIdentifier Then bundleIdentifier = String(projectSettings.ValueForKey("app.package")).Trim()
	If Not bundleIdentifier Then bundleIdentifier = processor.Option("company_identifier", "com.blitzmax") + "." + projectName.ToLower()
	Return bundleIdentifier
End Function

Function iOSProjectEscapedValue:String(value:String)
	Return value.Replace("\", "\\").Replace("~q", "\~q")
End Function

Function iOSFixAppId:String(id:String)
	id = id.Replace(" ", "") ' no spaces
	id = id.Replace("_", "") ' no underscores
	Return id
End Function

Function iOSCopyDefaultFiles(templatePath:String, appPath:String, projectSettings:TMap)
	Local assetPath:String = appPath + "/Assets.xcassets"
	Local iconAssetPath:String = assetPath + "/AppIcon.appiconset"
	Local launchImageAssetPath:String = assetPath + "/LaunchImage.imageset"
	CreateDir iconAssetPath, True
	If Not CopyFile(templatePath + "/main.m", appPath + "/main.m") Then Throw "Unable to copy iOS SDL3 entry point"
	If Not CopyFile(templatePath + "/Assets.xcassets/Contents.json", assetPath + "/Contents.json") Then Throw "Unable to copy iOS asset catalogue"
	If Not CopyFile(templatePath + "/Assets.xcassets/AppIcon.appiconset/Contents.json", iconAssetPath + "/Contents.json") Then Throw "Unable to copy iOS application icon metadata"

	Local launchImageView:String
	Local launchImageResource:String
	Local configuredLaunchImage:String = String(projectSettings.ValueForKey("ios.launch.image")).Trim()
	If configuredLaunchImage Then
		Local launchImagePath:String = ApplicationResourcePath(configuredLaunchImage)
		If FileType(launchImagePath) <> FILETYPE_FILE Then Throw "iOS launch image not found: " + launchImagePath
		Local launchImage:TPixmap = LoadPixmapPNG(launchImagePath)
		If Not launchImage Then Throw "Unable to load iOS launch image as PNG: " + launchImagePath
		CreateDir launchImageAssetPath, True
		If Not CopyFile(templatePath + "/Assets.xcassets/LaunchImage.imageset/Contents.json", launchImageAssetPath + "/Contents.json") Then Throw "Unable to copy iOS launch image metadata"
		If Not CopyFile(launchImagePath, launchImageAssetPath + "/LaunchImage.png") Then Throw "Unable to copy iOS launch image"
		launchImageView = "<subviews>~n" + ..
			"                            <imageView clipsSubviews=~qYES~q userInteractionEnabled=~qNO~q contentMode=~qscaleAspectFit~q image=~qLaunchImage~q translatesAutoresizingMaskIntoConstraints=~qNO~q id=~qBMX-launch-image~q/>~n" + ..
			"                        </subviews>~n" + ..
			"                        <constraints>~n" + ..
			"                            <constraint firstItem=~qBMX-launch-image~q firstAttribute=~qleading~q secondItem=~qBMX-launch-safe-area~q secondAttribute=~qleading~q id=~qBMX-launch-leading~q/>~n" + ..
			"                            <constraint firstItem=~qBMX-launch-image~q firstAttribute=~qtrailing~q secondItem=~qBMX-launch-safe-area~q secondAttribute=~qtrailing~q id=~qBMX-launch-trailing~q/>~n" + ..
			"                            <constraint firstItem=~qBMX-launch-image~q firstAttribute=~qtop~q secondItem=~qBMX-launch-safe-area~q secondAttribute=~qtop~q id=~qBMX-launch-top~q/>~n" + ..
			"                            <constraint firstItem=~qBMX-launch-image~q firstAttribute=~qbottom~q secondItem=~qBMX-launch-safe-area~q secondAttribute=~qbottom~q id=~qBMX-launch-bottom~q/>~n" + ..
			"                        </constraints>"
		launchImageResource = "<resources>~n" + ..
			"        <image name=~qLaunchImage~q width=~q" + launchImage.width + "~q height=~q" + launchImage.height + "~q/>~n" + ..
			"    </resources>"
	Else If FileType(launchImageAssetPath) = FILETYPE_DIR Then
		DeleteDir launchImageAssetPath, True
	End If

	Local launchStoryboard:String = LoadString(templatePath + "/LaunchScreen.storyboard")
	launchStoryboard = launchStoryboard.Replace("${IOS_LAUNCH_IMAGE_VIEW}", launchImageView)
	launchStoryboard = launchStoryboard.Replace("${IOS_LAUNCH_IMAGE_RESOURCE}", launchImageResource)
	launchStoryboard = launchStoryboard.Replace("${IOS_LAUNCH_BACKGROUND}", IOSStoryboardColor(ApplicationColor(projectSettings, "app.launch.background", "#000000")))
	SaveString launchStoryboard, appPath + "/LaunchScreen.storyboard"

	Local plist:String = LoadString(templatePath + "/Info.plist")
	plist = plist.Replace("${IOS_ORIENTATIONS}", IOSOrientationValues(String(projectSettings.ValueForKey("app.orientation"))))
	Local fullscreenValue:String = "false"
	If ApplicationSettingBool(projectSettings, "app.fullscreen", True) Then fullscreenValue = "true"
	plist = plist.Replace("${IOS_FULLSCREEN}", fullscreenValue)
	Local infoPlistOverlay:String = String(projectSettings.ValueForKey("ios.info.plist")).Trim()
	If infoPlistOverlay Then plist = MergePropertyList(plist, ApplicationResourcePath(infoPlistOverlay))
	SaveString plist, appPath + "/Info.plist"

	Local iconPath:String = String(projectSettings.ValueForKey("app.icon")).Trim()
	If iconPath And Not iconPath.StartsWith("/") Then iconPath = ExtractDir(RealPath(opt_infile)) + "/" + iconPath
	If Not iconPath Then iconPath = templatePath + "/Icon.png"
	If FileType(iconPath) <> FILETYPE_FILE Then Throw "iOS application icon not found: " + iconPath
	Local icon:TPixmap = LoadPixmapPNG(iconPath)
	If Not icon Then Throw "Unable to load iOS application icon as PNG: " + iconPath
	If icon.width <> icon.height Then Throw "iOS application icon must be square: " + iconPath
	Local destination:String = appPath + "/Assets.xcassets/AppIcon.appiconset/AppIcon.png"
	If Not SavePixmapPNG(ResizePixmap(icon, 1024, 1024), destination) Then Throw "Unable to write iOS application icon: " + destination
End Function

Function iOSProjectClean:String(Text:String, uuid:String)
	
	Local stack:TStringStack = New TStringStack
	
	For Local line:String = EachIn Text.Split("~n")
	
		If Not line.Trim().StartsWith(uuid) Then
			stack.AddLast(line)
		End If
	
	Next

	Return stack.Join("~n")
End Function

Function iOSProjectAppendFiles:String(Text:String, uuid:String, fileMap:TFileMap)
	
	Local offset:Int = -1
	
	offset = FindEol(Text, "/* Begin PBXBuildFile section */")
	If offset = -1 Then
		Return ""
	End If
	Text = Text[..offset] + iOSProjectBuildFiles(uuid, fileMap) + Text[offset..]

	offset = FindEol(Text,"/* Begin PBXFileReference section */")
	If offset  = -1 Then
		Return ""
	End If
	Text = Text[..offset] + iOSProjectFileRefs(uuid, fileMap) + Text[offset..]
	
	offset = FindEol(Text,"/* Begin PBXFrameworksBuildPhase section */")
	If offset <> -1 Then
		offset = FindEol(Text,"/* Frameworks */ = {",offset)
	End If
	If offset <> -1 Then
		offset = FindEol(Text,"files = (",offset)
	End If
	If offset = -1 Then
		Return ""
	End If
	Text = Text[..offset] + iOSProjectFrameworksBuildPhase(uuid, fileMap) + Text[offset..]
	
	offset = FindEol(Text,"/* Begin PBXResourcesBuildPhase section */")
	If offset <> -1 Then
		offset = FindEol(Text,"/* Resources */ = {",offset)
	End If
	If offset <> -1 Then
		offset = FindEol(Text,"files = (",offset)
	End If
	If offset = -1 Then
		Return ""
	End If
	Text = Text[..offset] + iOSProjectResourcesBuildPhase(uuid, fileMap) + Text[offset..]
	
	offset = FindEol(Text,"/* Begin PBXGroup section */")
	If offset <> -1 Then
		offset = FindEol(Text,"/* Resources */ = {",offset)
	End If
	If offset <> -1 Then
		offset = FindEol(Text,"children = (",offset)
	End If
	If offset = -1 Then
		Return ""
	End If
	Text = Text[..offset] + iOSProjectResourcesGroup(uuid, fileMap) + Text[offset..]

	offset = FindEol(Text,"/* Begin PBXGroup section */")
	If offset <> -1 Then
		offset = FindEol(Text,"/* Frameworks */ = {",offset)
	End If
	If offset <> -1 Then
		offset = FindEol(Text,"children = (",offset)
	End If
	If offset = -1 Then
		Return ""
	End If
	Text = Text[..offset] + iOSProjectFrameworksGroup(uuid, fileMap) + Text[offset..]
	
	offset = FindEol(Text,"/* Begin PBXGroup section */")
	If offset <> -1 Then
		offset = FindEol(Text,"/* libs */ = {",offset)
	End If
	If offset <> -1 Then
		offset = FindEol(Text,"children = (",offset)
	End If
	If offset = -1 Then
		Return ""
	End If
	Text = Text[..offset] + iOSProjectLibsGroup(uuid, fileMap) + Text[offset..]

	offset = FindEol(Text,"/* Begin PBXGroup section */")
	If offset <> -1 Then
		offset = FindEol(Text,"/* Objects */ = {",offset)
	End If
	If offset <> -1 Then
		offset = FindEol(Text,"children = (",offset)
	End If
	If offset = -1 Then
		Return ""
	End If
	Text = Text[..offset] + iOSProjectObjectsGroup(uuid, fileMap) + Text[offset..]

	offset = FindEol(Text,"/* Begin XCBuildConfiguration section */")
	If offset <> -1 Then
		offset = FindEol(Text,"/* Debug */ = {",offset)
	End If
	If offset <> -1 Then
		offset = FindEol(Text,"LIBRARY_SEARCH_PATHS = (",offset)
	End If
	If offset = -1 Then
		Return ""
	End If
	Text = Text[..offset] + iOSProjectLibSearchPaths(uuid, fileMap) + Text[offset..]

	offset = FindEol(Text,"/* Begin XCBuildConfiguration section */")
	If offset <> -1 Then
		offset = FindEol(Text,"/* Release */ = {",offset)
	End If
	If offset <> -1 Then
		offset = FindEol(Text,"LIBRARY_SEARCH_PATHS = (",offset)
	End If
	If offset = -1 Then
		Return ""
	End If
	Text = Text[..offset] + iOSProjectLibSearchPaths(uuid, fileMap) + Text[offset..]

	Return Text
End Function

Function iOSProjectBuildFiles:String(uuid:String, fileMap:TFileMap)

	Local stack:TStringStack = New TStringStack

	For Local f:TFileId = EachIn fileMap.buildFiles
		Local path:String = f.path
		Local id:String = f.id
		Local fileRef:String = fileMap.FileId(path, uuid, TFileMap.REF, f.kind)
		Local dir:String = ExtractDir(path)
		Local name:String = StripDir(path)

		If path.StartsWith("-framework") Then
			name = path[11..]
		End If
		
		Select f.kind
			Case TFileId.TYPE_ARC, TFileId.TYPE_OBJ, TFileId.TYPE_DYL
				stack.AddLast "~t~t" + id + " /* " + name + " */ = {isa = PBXBuildFile; fileRef = " + fileRef + "; };"
			Case TFileId.TYPE_DIR
				stack.AddLast "~t~t" + id + " /* " + name + " in Resources */ = {isa = PBXBuildFile; fileRef = " + fileRef + "; };"
			Case TFileId.TYPE_LIB, TFileId.TYPE_FRM
				stack.AddLast "~t~t" + id + " /* " + name + " in Frameworks */ = {isa = PBXBuildFile; fileRef = " + fileRef + "; };"
		End Select
	Next
	
	If stack.Count() Then
		stack.AddLast ""
	End If
	
	Return stack.Join("~n")
End Function

Function iOSProjectFileRefs:String(uuid:String, fileMap:TFileMap)

	Local stack:TStringStack = New TStringStack

	For Local path:String = EachIn fileMap.refFiles.Keys()
		Local id:String = String(fileMap.refFiles.ValueForKey(path))
		Local dir:String = ExtractDir(path)
		Local name:String = StripDir(path)
		
		Local fid:TFileId = fileMap.GetBuildFileIdForPath(path)
		
		Select fid.kind
			Case TFileId.TYPE_ARC
				stack.AddLast "~t~t" + id + " /* " + name + " */ = {isa = PBXFileReference; lastKnownFileType = archive.ar; name = " + name + "; path = ~q" + path + "~q; sourceTree = ~q<absolute>~q; };"
			Case TFileId.TYPE_OBJ
				stack.AddLast "~t~t" + id + " /* " + name + " */ = {isa = PBXFileReference; lastKnownFileType = ~qcompiled.mach-o.objfile~q; name = " + name + "; path = ~q" + path + "~q; sourceTree = ~q<absolute>~q; };"
			Case TFileId.TYPE_DYL
				stack.AddLast "~t~t" + id + " /* " + name + " */ = {isa = PBXFileReference; lastKnownFileType = ~qcompiled.mach-o.dylib~q; name = " + name + "; path = ~q" + path + "~q; sourceTree = ~q<absolute>~q; };"
			Case TFileId.TYPE_DIR
				stack.AddLast "~t~t" + id + " = {isa = PBXFileReference; lastKnownFileType = folder; path = ~q" + path + "~q; sourceTree = SOURCE_ROOT; };"

			Case TFileId.TYPE_LIB
				name = "lib" + path[2..] + ".a"
				Local found:Int = False
				' path should be provided as a -L...
				For Local p:String = EachIn fileMap.refFiles.Keys()
					If p.StartsWith("-L") Then
						Local libPath:String = p[2..].Replace("~q", "") + "/" + name
						If FileType(libPath) Then
							found = True
							stack.AddLast "~t~t" + id + " /* " + name + " */ = {isa = PBXFileReference; lastKnownFileType = archive.ar; name = " + name + "; path = ~q" + libPath + "~q; sourceTree = ~q<absolute>~q; };"
							Exit
						End If
					End If
				Next
				If Not found Then
					Print "WARNING : could not find file for library import '" + path + "'. Maybe LD_OPTS: -L...  was not defined?"
				End If

			Case TFileId.TYPE_FRM
				name = path[11..]
				stack.AddLast "~t~t" + id + " /* " + name + " */ = {isa = PBXFileReference; lastKnownFileType = wrapper.framework; name = " + name + ".framework; path = System/Library/Frameworks/" + name + ".framework; sourceTree = SDKROOT; };"
		End Select

	Next
	
	If stack.Count() Then
		stack.AddLast ""
	End If
	
	Return stack.Join("~n")
End Function

Function iOSProjectFrameworksBuildPhase:String(uuid:String, fileMap:TFileMap)
	Local stack:TStringStack = New TStringStack

	For Local f:TFileId = EachIn fileMap.buildFiles
		Local path:String = f.path
		Local id:String = f.id
		Local dir:String = ExtractDir(path)
		Local name:String = StripDir(path)
		
		Select ExtractExt(name)
			Case "a", "o"
				stack.AddLast "~t~t~t~t" + id + " /* " + name + " */"
		End Select
		
		If path.StartsWith("-l") Then
			name = "lib" + path[2..] + ".a"
			stack.AddLast "~t~t~t~t" + id + " /* " + name + " */"
		End If

		If path.StartsWith("-framework") Then
			name = path[11..]
			stack.AddLast "~t~t~t~t" + id + " /* " + name + ".framework in Frameworks */"
		End If
	Next
	
	If stack.Count() Then
		stack.AddLast ""
	End If
	
	Return stack.Join(",~n")
End Function

Function iOSProjectResourcesBuildPhase:String(uuid:String, fileMap:TFileMap)
	Local stack:TStringStack = New TStringStack

	For Local f:TFileId = EachIn fileMap.buildFiles
		Local path:String = f.path
		Local id:String = f.id
		
		If f.kind = TFileId.TYPE_DIR Then
			stack.AddLast "~t~t~t~t" + id + " /* " + path + " in Resources */"
		End If
	Next
	
	If stack.Count() Then
		stack.AddLast ""
	End If
	
	Return stack.Join(",~n")
End Function

Function iOSProjectResourcesGroup:String(uuid:String, fileMap:TFileMap)
	Local stack:TStringStack = New TStringStack

	For Local path:String = EachIn fileMap.refFiles.Keys()
		Local id:String = String(fileMap.refFiles.ValueForKey(path))
		
		Local fid:TFileId = fileMap.GetBuildFileIdForPath(path)
		
		If fid.kind = TFileId.TYPE_DIR Then
			stack.AddLast "~t~t~t~t" + id + " /* " + path + " */"
		End If
	Next
	
	If stack.Count() Then
		stack.AddLast ""
	End If
	
	Return stack.Join(",~n")
End Function

Function iOSProjectFrameworksGroup:String(uuid:String, fileMap:TFileMap)
	Local stack:TStringStack = New TStringStack

	For Local path:String = EachIn fileMap.refFiles.Keys()
		Local id:String = String(fileMap.refFiles.ValueForKey(path))
		
		If path.StartsWith("-framework") Then
			Local name:String = path[11..]
			stack.AddLast "~t~t~t~t" + id + " /* " + name + ".framework in Frameworks */"
		End If
	Next
	
	If stack.Count() Then
		stack.AddLast ""
	End If
	
	Return stack.Join(",~n")
End Function

Function iOSProjectLibsGroup:String(uuid:String, fileMap:TFileMap)
	Local stack:TStringStack = New TStringStack

	For Local path:String = EachIn fileMap.refFiles.Keys()
		Local id:String = String(fileMap.refFiles.ValueForKey(path))
		Local dir:String = ExtractDir(path)
		Local name:String = StripDir(path)
		
		Select ExtractExt(name)
			Case "a"
				stack.AddLast "~t~t~t~t" + id + " /* " + name + " */"
		End Select

		If path.StartsWith("-l") Then
			name = "lib" + path[2..] + ".a"
			stack.AddLast "~t~t~t~t" + id + " /* " + name + " */"
		End If
	Next
	
	If stack.Count() Then
		stack.AddLast ""
	End If
	
	Return stack.Join(",~n")
End Function

Function iOSProjectObjectsGroup:String(uuid:String, fileMap:TFileMap)
	Local stack:TStringStack = New TStringStack

	For Local path:String = EachIn fileMap.refFiles.Keys()
		Local id:String = String(fileMap.refFiles.ValueForKey(path))
		Local dir:String = ExtractDir(path)
		Local name:String = StripDir(path)
		
		Select ExtractExt(name)
			Case "o"
				stack.AddLast "~t~t~t~t" + id + " /* " + name + " */"
		End Select
	Next
	
	If stack.Count() Then
		stack.AddLast ""
	End If
	
	Return stack.Join(",~n")
End Function

Function iOSProjectLibSearchPaths:String(uuid:String, fileMap:TFileMap)

	Local stack:TStringStack = New TStringStack

	For Local f:TFileId = EachIn fileMap.buildFiles
		Local path:String = f.path
		Local dir:String = ExtractDir(path)
		Local name:String = StripDir(path)

		Select ExtractExt(name)
			Case "a"
				stack.AddLast "~t~t~t~t~q" + EscapeSpaces(dir) + "~q"
		End Select
		
		If path.StartsWith("-L") Then
			stack.AddLast("~t~t~t~t~q" + EscapeSpaces(path[2..]) + "~q")
		End If
		
	Next
	
	If stack.Count() Then
		stack.AddLast ""
	End If
	
	Return stack.Join(",~n")
End Function

Function MakeUpx()
	If processor.Platform() = "emscripten" Or processor.Platform() = "nx" Or processor.Platform() = "ios" Then
		Return
	End If
	
	Local upx:String = BlitzMaxPath() + "/bin/upx"
?win32
	upx :+ ".exe"
?
	If Not opt_quiet Then
		Print "Packing:" + StripDir(opt_outfile)
	End If
	
	If FileType(upx) <> FILETYPE_FILE Then
		If Not opt_quiet Then
			Print "WARNING: Missing UPX : " + upx
		End If
		Return
	End If
	
	Local cmd:String = upx + " -9 "
	If Not opt_verbose Then
		cmd :+ "-qqq "
	Else
		cmd :+ "-qq "
	End If
	
	cmd :+ CQuote(opt_outfile)
	
	Sys(cmd)
End Function

Function FindEOL:Int(Text:String, substr:String, start:Int = 0)
	Local i:Int = Text.Find(substr, start)
	If i = -1 Then
		Return -1
	End If
	i :+ substr.Length
	Local eol:Int = Text.Find("~n", i) + 1
	If eol = 0 Then
		Return Text.Length
	End If
	Return eol
End Function

Function ConcatString:String(a1:String, a2:String, a3:String, a4:String, a5:String = Null, a6:String = Null, a7:String = Null)
	Local s:TStringBuilder = New TStringBuilder(128)
	s.Append(a1).Append(a2).Append(a3).Append(a4)
	If a5 s.Append(a5)
	If a6 s.Append(a6)
	If a7 s.Append(a7)
	Return s.ToString()
End Function

Type TStringStack Extends TList

	Method Join:String(s:String)
		Local arr:String[] = New String[count()]
		Local index:Int
		For Local t:String = EachIn Self
			arr[index] = t
			index :+ 1
		Next
		
		Return s.Join(arr)
	End Method

End Type

Type TFileId

	Const TYPE_OBJ:Int = 1
	Const TYPE_ARC:Int = 2
	Const TYPE_DYL:Int = 3
	Const TYPE_LIB:Int = 4
	Const TYPE_FRM:Int = 5
	Const TYPE_DIR:Int = 6

	Field path:String
	Field id:String
	
	Field kind:Int
End Type

Type TFileMap

	Const BUILD:Int = 0
	Const REF:Int = 1

	Field lastId:Int = 0

	Field refFiles:TMap = New TMap
	Field buildFiles:TList = New TList
	
	Method FileId:String(path:String, uuid:String, kind:Int = BUILD, fileKind:Int = 0)
	
		Local id:String
		If kind = BUILD Then
			Local f:TFileId = GetBuildFileIdForPath(path)
			If f Then
				id = f.id
			End If
		Else
			id = String(refFiles.ValueForKey(path))
		End If
		
		If id Then 
			Return id
		End If
		
		Local file:String = "0000000000000" + lastId
		
		id = uuid + file[file.length - 13..]
		
		If kind = BUILD Then
			Local f:TFileId = New TFileId
			f.path = path
			f.id = id
			f.kind = fileKind
			buildFiles.AddLast(f)
		Else
			refFiles.Insert(path, id)
		End If
		
		lastId :+ 1
		
		Return id
	End Method
	
	Method GetBuildFileIdForPath:TFileId(path:String)
		For Local f:TFileId = EachIn buildFiles
			If f.path = path Then
				Return f
			End If
		Next
	End Method

End Type

Type TOrderedMap Extends TMap

	Field _keys:TList = New TList

	Method Insert( key:Object,value:Object )
		If Not Contains(key) Then
			_keys.AddLast(key)
		End If
		Super.Insert(key, value)
	End Method
	
	Method Remove:Int( key:Object )
		_keys.Remove(key)
		Return Super.Remove(key)
	End Method

	Method OrderedKeys:TList()
		Return _keys
	End Method

End Type

Type TBootstrapConfig
	Field assets:TBootstrapAsset[]
	Field targets:TBootstrapTarget[]
	
	Method CopyAssets(dest:String)
	
		For Local asset:TBootstrapAsset = EachIn assets
		
			Print "processing " + asset.name
			
			Local basePath:String
			
			Select asset.assetType
				Case "m"
					basePath = "mod/" + asset.name.Replace(".",".mod/")+".mod"
				Case "a"
					basePath = "src/" + asset.name
				Default
					Continue
			End Select

			Local maxBase:String = BlitzMaxPath() + "/" + basePath
			
			If Not FileType(maxBase) Throw TBmkMessages.BootstrapAssetDirectoryMissing(basePath).Render()
			If FileType(maxBase) <> FILETYPE_DIR Throw TBmkMessages.BootstrapAssetNotDirectory(basePath).Render()
			
			Local destBase:String = dest + "/" + basePath
			If Not CreateDir(destBase, True) Throw TBmkMessages.BootstrapAssetDestinationCreationFailed(basePath).Render()
			
			For Local part:String = EachIn asset.parts
				
				If part.StartsWith("*") Then
					' copy files
					FileCopy(maxBase, destBase, part[1..])
				Else
					' copy dir
					Local srcDir:String = maxBase + "/" + part
					Local destDir:String = destBase + "/" + part
					
					DirCopy(srcDir, destDir)
				End If
				
			Next
			
		Next
	
	End Method
	
	Method DirCopy(src:String, dest:String)
		If Not FileType(src) Throw TBmkMessages.BootstrapSourceDirectoryMissing(src).Render()
		If Not CreateDir(dest, True) Throw TBmkMessages.BootstrapDirectoryCreationFailed(dest).Render()
		
		If Not CreateDir(dest + "/.bmx") Throw TBmkMessages.BootstrapDirectoryCreationFailed(dest + "/.bmx").Render()
	
		For Local file:String = EachIn LoadDir( src )
			If file.EndsWith(".bmx") Then
				Continue
			End If
			
			Local filePath:String = src + "/" + file
			
			Select FileType( filePath )
				Case FILETYPE_DIR
					DirCopy( filePath, dest + "/" + file )
				Case FILETYPE_FILE
					CopyFile( filePath, dest + "/" + file )
			End Select
		Next
		
		If LoadDir(dest + "/.bmx").Length = 0 Then
			CreateFile(dest + "/.bmx/.gitkeep")
		End If
	End Method
	
	Method FileCopy(src:String, dest:String, suffix:String)
		
		If Not CreateDir(dest + "/.bmx") Throw TBmkMessages.BootstrapDirectoryCreationFailed(dest + "/.bmx").Render()
	
		For Local file:String = EachIn LoadDir( src )
			If Not file.EndsWith(suffix) Then
				Continue
			End If
			
			Local filePath:String = src + "/" + file
			
			If FileType(filePath) = FILETYPE_FILE Then
				CopyFile(filePath, dest + "/" + file)
			End If
		Next
	End Method
	
	Method CopySources(dest:String, sources:TList)
		Local bmxRoot:String = "$BMX_ROOT"
		If processor.Platform() = "win32" Then
			bmxRoot = "%BMX_ROOT%"
		End If
	
		For Local path:String = EachIn sources
			Local srcPath:String = path.Replace(bmxRoot, BlitzMaxPath())
			Local destPath:String = path.Replace(bmxRoot, dest)
			
			CreateDir(ExtractDir(destPath), True)
			
			If Not FileType(srcPath) Throw TBmkMessages.BootstrapSourceMissing(srcPath).Render()

			' Incbin assembly must use the absolute resource path while this
			' generation build runs, but the copied bootstrap is relocatable and
			' its build scripts execute from src/<application>. Rebase SDK-owned
			' resources to that directory without altering the generation cache.
			Local normalizedPath:String = srcPath.Replace("\", "/").ToLower()
			If normalizedPath.EndsWith(".incbin.c") Or normalizedPath.EndsWith(".incbin2.c") Then
				SaveText(BootstrapPortableIncbinSource(LoadText(srcPath), BlitzMaxPath()), destPath)
			Else
				CopyFile(srcPath, destPath)
			End If
		Next
	End Method
	
	Method CopyScripts(dest:String, app:TBootstrapAsset)
		dest = dest + "/src/" + app.name
		Local src:String = BlitzMaxPath() + "/src/" + app.name
		
		Local ld:String = "/ld." + processor.AppDet() + ".txt"
		Local build:String = "/" + processor.AppDet() + ".build"
		If processor.Platform() = "win32" Then build :+ ".bat"
		
		Local ldSrcPath:String = src + ld
		Local buildSrcPath:String = src + build
		
		If Not FileType(ldSrcPath) Throw TBmkMessages.BootstrapLinkerScriptMissing(ldSrcPath).Render()
		If Not FileType(buildSrcPath) Throw TBmkMessages.BootstrapBuildScriptMissing(buildSrcPath).Render()
		
		CopyFile(ldSrcPath, dest + ld)
		CopyFile(buildSrcPath, dest + build)
	End Method
	
End Type

Function BootstrapPortableIncbinSource:String(content:String, sdkRoot:String)
	Local escapedRoot:String = sdkRoot.Replace("\", "\\")
	content = content.Replace(escapedRoot + "\\", "../../")
	Local normalizedRoot:String = sdkRoot.Replace("\", "/")
	Return content.Replace(normalizedRoot + "/", "../../")
End Function

Type TBootstrapAsset
	Field assetType:String
	Field name:String
	Field parts:String[]
End Type

Type TBootstrapTarget
	Field platform:String
	Field arch:String
End Type

Function LoadBootstrapConfig:TBootstrapConfig()
	Const config:String = "bin/bootstrap2.cfg"
	Local file:String = BlitzMaxPath() + "/" + config
	If Not FileType(file) Then
		Throw TBmkMessages.BootstrapConfigurationMissing(config).Render()
	End If
	
	Local cfg:String = LoadText(file).Trim()
	If cfg Then
		Local LINES:String[] = cfg.Split("~n")
		Local assets:String[]
		
		For Local line:String = EachIn LINES
			line = line.Trim()
			If line And Not line.StartsWith("#") Then
				assets :+ [line]
			End If
		Next
		
		Local boot:TBootstrapConfig = New TBootstrapConfig
		'boot.assets = New TBootstrapAsset[assets.length]
		
		'Local i:Int
		For Local assetLine:String = EachIn assets
			Local parts:String[] = SplitByWhitespace(assetLine)
			If parts And parts.length > 1 Then
				Select parts[0]
					Case "t"
						Local target:TBootstrapTarget = New TBootstrapTarget
						target.platform = parts[1]
						target.arch = parts[2]
						
						boot.targets :+ [target]
					Default
						Local asset:TBootstrapAsset = New TBootstrapAsset
						asset.assetType = parts[0]
						asset.name = parts[1]
						If parts.length > 2 Then
							asset.parts = parts[2..]
						End If
						
						boot.assets :+ [asset]
						
						'i :+ 1
				End Select
			End If
		Next
		
		Return boot
	Else
		Throw TBmkMessages.BootstrapConfigurationLoadFailed(config).Render()
	End If
End Function

Function SplitByWhitespace:String[](input:String)
    Local result:String[] = New String[0]
    Local tempString:String = ""
    
    For Local i:Int = 0 Until input.Length
        Local char:Int = input[i]

		If char = 32 Or char = 9 Or char = 10 Or char = 13 Then

			If tempString.Length > 0 Then
                result :+ [tempString]
                tempString = ""
            End If
        Else
            tempString :+ Chr(char)
        End If
    Next
    
    If tempString.Length > 0 Then
        result :+ [tempString]
    End If
    
    Return result
End Function


Extern
	Function bmx_setfiletimenow(path:String)

	Function bmx_hash_createState:Byte Ptr()
	Function bmx_hash_reset(state:Byte Ptr)
	Function bmx_hash_update(state:Byte Ptr, data:Byte Ptr, length:Int)
	Function bmx_hash_digest:String(state:Byte Ptr)
	Function bmx_hash_free(state:Byte Ptr)
End Extern

Function SetFileTimeNow(path:String)
	bmx_setfiletimenow(path)
End Function

Type TFileHash

	Const BUFFER_SIZE:Int = 8192

	Field statePtr:Byte Ptr
	Field data:Byte Ptr
	
	Method Create:TFileHash()
		statePtr = bmx_hash_createState()
		data = MemAlloc(BUFFER_SIZE)
		Return Self
	End Method
	
	Method CalculateHash:String(stream:TStream)
	
		bmx_hash_reset(statePtr)
		MemClear(data, BUFFER_SIZE)

		While True
			Local read:Int = stream.Read(data, BUFFER_SIZE)

			bmx_hash_update(statePtr, data, read)
			
			If read < BUFFER_SIZE Then
				Exit
			End If

		Wend
		
		Return bmx_hash_digest(statePtr)
		
	End Method
	
	Method Free()
		If statePtr Then
			bmx_hash_free(statePtr)
			statePtr = Null
		End If

		If data Then
			MemFree(data)
			data = Null
		End If
	End Method

	Method Delete()
		Free()
	End Method

End Type

Function CalculateFileHash:String(path:String)
	
	If FileType(path) = FILETYPE_FILE Then

		Local fileHasher:TFileHash = New TFileHash.Create()

		Local stream:TStream = ReadStream(path)
		Local fileHash:String = fileHasher.CalculateHash(stream)
		stream.Close()
		
		fileHasher.Free()
		
		Return fileHash
	End If
	
	Return Null
End Function
