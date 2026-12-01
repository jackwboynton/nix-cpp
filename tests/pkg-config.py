"""Exercise errors that must not degrade into an accidental dynamic link."""
import json
from pathlib import Path
import subprocess
import sys

script, vendor = sys.argv[1:]
base = dict(module="selected", linkage="static", libraryFile="lib/libselected.a",
            package=vendor, paths=[vendor + "/lib/pkgconfig"], provided=["leaf"], artifacts=[])
for index, (patch, message) in enumerate([
    ({"provided": []}, "declare its dependency provider"),
    ({"libraryFile": "lib/missing.a"}, "missing library artifact"),
    ({"libraryFile": "lib/libleaf.a"}, "missing library artifact"),
]):
    config = Path(f"config-{index}.json")
    config.write_text(json.dumps(base | patch))
    result = subprocess.run([sys.executable, script, str(config), f"bad-{index}"],
                            text=True, capture_output=True)
    assert result.returncode != 0 and message in result.stderr, result

# Preserve ordering and quoting of raw flags, including framework pairs. This
# checks extraction only, so the fixture is meaningful on Linux and Darwin.
pc = Path("pc")
pc.mkdir()
(pc / "raw.pc").write_text("""Name: raw
Description: flags
Version: 1
Libs: -lselected -framework CoreFoundation -framework Security
Libs.private: -pthread -lm -Wl,--start-group -lalpha -lbeta -Wl,--end-group
Cflags: -DVALUE=\\"with\\ space\\"
""")
config = base | dict(module="raw", paths=[str(pc.resolve())], provided=[])
Path("raw.json").write_text(json.dumps(config))
subprocess.run([sys.executable, script, "raw.json", "raw-usage"], check=True)
import shlex
flags = shlex.split(Path("raw-usage/libs.rsp").read_text())
assert flags == ["-framework", "CoreFoundation", "-framework", "Security", "-pthread", "-lm",
                 "-Wl,--start-group", "-lalpha", "-lbeta", "-Wl,--end-group"], flags
