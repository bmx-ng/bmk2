"""Run with Python 3 on Windows, passing the path to BMK and optionally x86 or x64."""
import subprocess
import sys
import tempfile
import time
from pathlib import Path


def run(bmk, arch):
    with tempfile.TemporaryDirectory(prefix="bmk-") as tmp:
        root = Path(tmp)
        project = root / "проект 1" / "目录"
        project.mkdir(parents=True)
        main = project / "новый 1.bmx"
        imported = project / "проверка.bmx"
        main.write_text(
            'SuperStrict\nFramework BRL.StandardIO\nImport "проверка.bmx"\n'
            'Print Identity<Int>(Value())\nFunction Identity<T>:T(v:T)\n'
            '    Return v\nEnd Function\n',
            encoding="utf-8",
        )
        exe = main.with_suffix(".exe")
        obj = project / ".bmx" / f"{imported.name}.release.win32.{arch}.o"
        stamp = obj.with_suffix(".bmxbuild.stamp")

        def update(value):
            imported.write_text(f"SuperStrict\nFunction Value:Int()\nReturn {value}\nEnd Function\n",
                                encoding="utf-8")

        def build(value, output=exe, extra=(), locked=False):
            args = [bmk, "makeapp", "-r", "-g", arch, "-t", "console", *extra]
            if output != exe:
                args.extend(["-o", output])
            with subprocess.Popen([*args, main], cwd=root, stdout=subprocess.PIPE,
                                  stderr=subprocess.STDOUT) as result:
                log, _ = result.communicate()
                staged = bmk.parent.parent / "tmp"
                if list(staged.glob(f"native.bmk-tmp-{result.pid}-*")):
                    raise AssertionError("Temporary native files left behind")
            if list(root.rglob("*.bmk-tmp-*")):
                raise AssertionError("Temporary outputs left behind")
            if locked:
                if not result.returncode or b"Win32 error" not in log:
                    sys.stderr.buffer.write(log)
                    raise AssertionError("Expected a native output lock error")
                return
            if result.returncode:
                sys.stderr.buffer.write(log)
                raise RuntimeError(f"{arch} build failed")
            with output.open("rb") as binary:
                binary.seek(0x3C)
                binary.seek(int.from_bytes(binary.read(4), "little"))
                if binary.read(6) != b"PE\0\0" + {"x86": b"\x4c\x01", "x64": b"\x64\x86"}[arch]:
                    raise AssertionError(f"Wrong architecture for {arch}")
            actual = subprocess.check_output([output], cwd=root).strip()
            if actual != str(value).encode():
                raise AssertionError((arch, value, actual))
            return [p.stat().st_mtime_ns for p in (obj, stamp, output)]

        update(42)
        first = build(42)
        if build(42) != first:
            raise AssertionError("Unchanged build rewrote an object, stamp or executable")
        time.sleep(1.1)  # BMK compares source times in whole seconds.
        update(73)
        # Windows local disks deny replacement while this handle is open.
        # Network shares can allow deletion despite an open handle.
        if root.drive.lower() == "c:":
            original = exe.read_bytes()
            with exe.open("rb"):
                build(73, locked=True)
            if exe.read_bytes() != original:
                raise AssertionError("Failed publication changed the working executable")
        build(73)
        obj.unlink()  # Force the synchronous compiler path too.
        build(73, root / "другой 2.exe", ["-single"])
        # Windows can hold an image open briefly after the process has exited.
        for out in (exe, root / "другой 2.exe"):
            for attempt in range(20):
                try:
                    out.unlink()
                    break
                except PermissionError:
                    if attempt == 19:
                        raise
                    time.sleep(0.05)
    print(f"Windows Unicode paths passed on {arch}", flush=True)


if __name__ == "__main__":
    for target in sys.argv[2:] or ["x86", "x64"]:
        run(Path(sys.argv[1]).resolve(), target)
