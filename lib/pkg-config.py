"""Extract one .pc component; leave graph traversal to the Nix dependency model."""

import json
import os
from pathlib import Path
import re
import shlex
import subprocess
import sys


def main(config, output):
    os.environ["PKG_CONFIG_PATH"] = os.pathsep.join(config["paths"])
    # Never resolve against libraries installed on the build machine.
    os.environ["PKG_CONFIG_LIBDIR"] = ""
    os.environ.pop("PKG_CONFIG_MAXIMUM_TRAVERSE_DEPTH", None)
    module = config["module"]

    def query(flag, requirement=module):
        return subprocess.check_output(
            ["pkgconf", "--maximum-traverse-depth=1", "--print-errors",
             "--shared", flag, requirement], text=True
        ).strip()

    # An undeclared Requires edge would otherwise silently disappear because
    # these queries deliberately read only the selected component's own flags.
    required = query("--print-requires").splitlines()
    if config["linkage"] == "static":
        required += query("--print-requires-private").splitlines()
    for requirement in required:
        name = re.split(r"[\s<>=!]", requirement, maxsplit=1)[0]
        if name not in config["provided"]:
            raise ValueError(f"{module} requires {requirement}; declare its dependency provider")
        query("--exists", requirement)

    def field(name):
        return shlex.split(subprocess.check_output(
            ["cpp-pkg-config-field", name, module], text=True))

    cflags = field("Cflags")
    libs = field("Libs")
    if config["linkage"] == "static":
        libs += field("Libs.private")
        cflags += field("Cflags.private")

    def names(path):
        filename = Path(path).name
        stem = re.sub(r"(?:\.dll\.a|\.a|\.lib|\.dylib|\.so(?:\..*)?)$", "", filename)
        return {path, "-l:" + filename, "-l" + stem.removeprefix("lib")}

    owned = set()
    if config["libraryFile"] is not None:
        own = str(Path(config["package"]) / config["libraryFile"])
        if not Path(own).is_file():
            raise ValueError(f"{module}: missing library artifact {own}")
        owned = names(own)
        if not owned.intersection(libs):
            raise ValueError(f"{module}: Libs does not identify {own}")

    # Exact artifacts are emitted by Ninja in dependency order. Keep system
    # libraries, frameworks and other raw flags in their original order.
    for artifact in config["artifacts"]:
        owned.update(names(artifact))
    libs = [flag for flag in libs if flag not in owned]
    if config["linkage"] == "header-only" and libs:
        raise ValueError(f"{module}: header-only provider has link requirements")

    output.mkdir(parents=True)
    for kind, flags in (("cflags", cflags), ("libs", libs)):
        (output / f"{kind}.rsp").write_text(shlex.join(flags) + "\n")


if __name__ == "__main__":
    try:
        main(json.loads(Path(sys.argv[1]).read_text()), Path(sys.argv[2]))
    except (ValueError, subprocess.CalledProcessError) as error:
        sys.exit(f"cpp.pkgConfig: {error}")
